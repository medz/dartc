part of 'compare.dart';

void _referenceCommand(List<String> own, int split, List<String> options) {
  if (own case [_, final base, final notes] when split < 0) {
    _fromNotes(base, notes);
  } else if (own case [
    _,
    final base,
    final program,
    final c,
    final assembly,
    final oracle,
    ...final args,
  ]) {
    compareReferences(
      base,
      program,
      c,
      assembly,
      oracle,
      arguments: args,
      options: options,
    );
  } else {
    stderr.writeln(_usage);
    exit(64);
  }
}

/// Extract the named sources of a trusted native comparison.
String Function(String) referenceSources(String notes, Directory directory) {
  final text = File(notes).readAsStringSync().replaceAll('\r\n', '\n');
  final blocks = RegExp(
    r'^```\w+ ([\w.]+)\n([\s\S]*?)^```$',
    multiLine: true,
  ).allMatches(text);
  final sources = {for (final block in blocks) block[1]!: block[2]!};
  return (name) {
    final source = sources[name];
    if (source == null) throw FormatException('$notes has no $name block.');
    return (File('${directory.path}/$name')..writeAsStringSync(source)).path;
  };
}

/// Rebuilds one published reference on the current native host.
void _fromNotes(String base, String notes) {
  final target = _target();
  final directory = Directory.systemTemp.createTempSync('dartc-probe-');
  try {
    String path(String name) => '${directory.path}/$name';
    final extract = referenceSources(notes, directory);
    final caller = extract('caller.c');
    final kernel = extract('kernel.c');
    final asm = extract('${target.split('-').last}.S');
    final source = extract('program.dart');
    final expected = extract('stdout');
    final program = path(
      'dartc-${File(notes).uri.pathSegments.last.split('.').first}',
    );
    const options = ['--only-ssa', '--report-backend'];
    for (final strict in [false, true]) {
      final out = strict ? program : path('default');
      final report = _run('build/dartc', [
        source,
        if (strict) ...options else '--report-backend',
        '-o',
        out,
      ], _repository()).stdout;
      print('${strict ? 'strict' : 'default'}: ${report.toString().trim()}');
      if (report != 'backend=ssa target=$target\n' ||
          _run(out, [], null).stdout != File(expected).readAsStringSync()) {
        throw StateError('$target did not run the requested SSA program.');
      }
    }

    print(_first(_run('clang', ['--version'], null)));
    for (final (name, work) in [('c', kernel), ('assembly', asm)]) {
      _run('clang', [
        '-O2',
        '-g0',
        '-fwrapv',
        caller,
        work,
        '-o',
        path(name),
      ], null);
    }
    compareReferences(
      base,
      program,
      path('c'),
      path('assembly'),
      expected,
      options: options,
    );
  } finally {
    directory.deleteSync(recursive: true);
  }
}

/// Compare public compiler commands and their products separately. The
/// caller supplies an answer independent of both implementations.
bool compareSdk(
  String compiler,
  String source,
  String timer,
  Directory scratch,
  ExpectedOutput answer, {
  required String name,
  required int rounds,
  required List<String> options,
  List<String> arguments = const [],
}) {
  final dartc = [compiler, source, ...options];
  final builds = [
    (name: 'dartc', command: dartc),
    (
      name: 'SDK',
      command: [Platform.resolvedExecutable, 'compile', 'exe', source],
    ),
    (name: 'control', command: dartc),
  ];
  final apps = [for (final b in builds) '${scratch.path}/app-${b.name}'];
  final labels = [for (final b in builds) b.name];
  final times = [for (final _ in builds) <_Reading>[]];
  final order = List.generate(12, (n) => benchOrder(n, builds.length));
  print('\n### Public compiler commands for $rounds rounds\n');
  for (var n = -1; n < order.length; n++) {
    for (final i in n < 0 ? [0, 1, 2] : order[n]) {
      final result = _run(timer, [...builds[i].command, '-o', apps[i]], null);
      if (i != 1 &&
          !(result.stdout as String).contains('target=${_target()}')) {
        throw StateError('Compiler selected a different target.');
      }
      if (n >= 0) times[i].add(_nativeSample(result.stderr as String));
    }
  }
  final buildsTimed = times.map(_Sample.new).toList();
  recordMeasurement('compiler', name, {
    'order': order,
    'options': options,
    'arms': [
      for (final (i, t) in buildsTimed.indexed) t.report(labels[i], apps[i], 1),
    ],
  });
  print('| Compiler | Build µs | Spread µs | Peak RSS B |');
  print('| --- | ---: | ---: | ---: |');
  for (final (i, t) in buildsTimed.indexed) {
    print('| ${labels[i]} | ${t.median} | ${t.spread} | ${t.rss} |');
  }
  final sdk = Process.runSync(apps[1], arguments);
  if (sdk.exitCode != 0) {
    final message = (sdk.stderr as String).trim().split('\n').take(2).join(' ');
    print(
      'SDK program exited ${sdk.exitCode}. $message '
      'Text ${textBytes(apps[1])} B, file ${File(apps[1]).lengthSync()} B.',
    );
    recordMeasurement('sdk-exit', name, {'status': sdk.exitCode});
    return false;
  }
  final samples = _time(
    apps,
    arguments,
    answer,
    referenceRuns,
    timer,
    name: name,
    kind: 'sdk',
    labels: labels,
    work: rounds,
  );
  _applicationRows(apps, labels, samples, rounds);
  return true;
}

void _applicationRows(
  List<String> apps,
  List<String> labels,
  List<_Sample> samples,
  int rounds,
) {
  print(
    '\n| Program | Time µs | Spread µs | Work/s | Peak RSS B | Text B | File B |',
  );
  print('| --- | ---: | ---: | ---: | ---: | ---: | ---: |');
  for (final (i, t) in samples.indexed) {
    final rate = (rounds * 1000000 / t.median).round();
    print(
      '| ${labels[i]} | ${t.median} | ${t.spread} | $rate | ${t.rss} | '
      '${textBytes(apps[i])} | ${File(apps[i]).lengthSync()} |',
    );
  }
}
