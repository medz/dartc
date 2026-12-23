part of 'compare.dart';

void _referenceCommand(List<String> own, int split, List<String> options) {
  if (own case [_, final base, final path] when split < 0) {
    for (final notes in _notes(path)) {
      _fromNotes(base, notes);
    }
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

/// The notes at [path], or all of those in it if it is a directory.
List<String> _notes(String path) => FileSystemEntity.isDirectorySync(path)
    ? ([
        for (final entry in Directory(path).listSync())
          if (entry.path.endsWith('.md')) entry.path,
      ]..sort())
    : [path];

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

void _buildControl(List<String> sources, String include, String output) =>
    _run('clang', [
      '-O2',
      '-g0',
      '-fwrapv',
      // A control counts only the shared functions that it calls.
      if (Platform.isMacOS)
        '-Wl,-dead_strip'
      else ...[
        '-ffunction-sections',
        '-Wl,--gc-sections',
      ],
      '-I',
      include,
      ...sources,
      '-o',
      output,
    ], null);

/// Rebuilds one published reference on the current native host. A program
/// that SSA refuses leaves the native controls to measure.
void _fromNotes(String base, String notes) {
  final target = _target();
  final directory = Directory.systemTemp.createTempSync('dartc-probe-');
  try {
    String path(String name) => '${directory.path}/$name';
    final extract = referenceSources(notes, directory);
    final caller = extract('caller.c');
    final kernel = extract('kernel.c');
    final text = File(notes).readAsStringSync();
    bool has(String name) => text.contains(' $name\n');
    final code = '${target.split('-').last}.S';
    final asm = has(code) ? extract(code) : null;
    final source = extract('program.dart');
    // A program with several lines of arguments has an answer for each, by
    // the first of them.
    final cases = [
      for (final arguments in argumentLines(File(source)))
        (
          arguments,
          extract(
            has('stdout.${arguments.firstOrNull}')
                ? 'stdout.${arguments.first}'
                : 'stdout',
          ),
        ),
    ];
    final (arguments, expected) = cases.first;
    final answer = ExpectedOutput(File(expected).readAsStringSync());
    final name = File(notes).uri.pathSegments.last.split('.').first;
    final program = path('dartc-$name');
    const options = ['--only-ssa', '--report-backend'];
    final build = ['${_repository()}/build/dartc', source];
    print('\n### $name\n');
    final refusal = _probe([...build, ...options], program, arguments, answer);
    final report = _run(build.first, [
      source,
      '--report-backend',
      '-o',
      path('default'),
    ], null);
    print('strict: ${refusal ?? 'backend=ssa target=$target'}');
    print('default: ${_first(report)}');
    _checkReport(report, strict: refusal == null);
    if (!answer.accepts(
      _run(path('default'), arguments, null).stdout as String,
    )) {
      throw StateError('Unexpected default output for $notes');
    }

    print(_first(_run('clang', ['--version'], null)));
    final links = [
      for (final line in RegExp(
        '^// Links(?: on ${Platform.operatingSystem})?: (.*)\$',
        multiLine: true,
      ).allMatches(text))
        ...line[1]!.split(' '),
    ];
    final include = File(notes).parent.path;
    _buildControl([caller, kernel, ...links], include, path('c'));
    if (asm != null) _buildControl([caller, asm], include, path('assembly'));
    for (final (arguments, expected) in cases) {
      if (cases.length > 1) print('\n#### ${arguments.join(' ')}\n');
      compareReferences(
        base,
        program,
        path('c'),
        asm == null ? null : path('assembly'),
        expected,
        arguments: arguments,
        options: options,
        refusal: refusal,
      );
    }
  } finally {
    directory.deleteSync(recursive: true);
  }
}

/// Compare public compiler commands and their products separately. The
/// caller supplies an answer independent of both implementations.
bool compareSdk(
  ({String current, String previous}) compilers,
  String source,
  String timer,
  Directory scratch,
  ExpectedOutput answer, {
  required String name,
  required String sourceSha256,
  required int rounds,
  required List<String> options,
  List<String> arguments = const [],
}) {
  String app(String label) => '${scratch.path}/app-$label';
  final dartc = [compilers.current, source, ...options];
  final previous = [compilers.previous, source, ...options];
  final strict = options.contains('--only-ssa');
  final refusal = strict
      ? _probe(previous, app('before'), arguments, answer)
      : null;
  if (refusal != null) print('Baseline SSA refusal: $refusal');
  final commands = {
    'dartc': dartc,
    'SDK': [Platform.resolvedExecutable, 'compile', 'exe', source],
    'control': dartc,
    if (strict && refusal == null) 'before': previous,
  };
  final compilersTimed = commands.keys.toList();
  print('\n### Public compiler commands for $name\n');
  final (order, times) = _buildTimes(timer, [
    for (final label in compilersTimed) [...commands[label]!, '-o', app(label)],
  ], strict: strict);
  recordMeasurement('compiler', name, {
    'order': order,
    'options': options,
    'sourceSha256': sourceSha256,
    'expectedSha256': answer.hash,
    'refusal': ?refusal,
    'arms': [
      for (final (i, label) in compilersTimed.indexed)
        times[i].report(label, app(label), 1),
    ],
  });
  print('| Compiler | Build µs | Spread µs | Peak RSS B |');
  print('| --- | ---: | ---: | ---: |');
  for (final (i, t) in times.indexed) {
    print('| ${compilersTimed[i]} | ${t.median} | ${t.spread} | ${t.rss} |');
  }

  // Executables are compared with the baseline separately.
  final labels = compilersTimed.take(3).toList();
  final apps = labels.map(app).toList();
  final sdk = Process.runSync(apps[1], arguments);
  if (sdk.exitCode != 0) {
    print(
      'SDK program exited ${sdk.exitCode}. '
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

void _checkReport(ProcessResult result, {required bool strict}) {
  final report = (result.stdout as String).trim().split('\n').first;
  final target = 'target=${_target()}';
  if (!report.endsWith(' $target') ||
      strict && report != 'backend=ssa $target') {
    throw StateError('Unexpected compiler report: $report');
  }
}

// The warm-up doubles as the capability check. A refusal has no time.
String? _probe(
  List<String> command,
  String output,
  List<String> arguments,
  ExpectedOutput answer,
) {
  final result = Process.runSync(command.first, [
    ...command.skip(1),
    '-o',
    output,
  ]);
  if (result.exitCode != 0) {
    final message = result.stderr as String;
    final refusal = message
        .split('\n')
        .where((s) => s.contains('Not supported yet:'))
        .firstOrNull;
    if (refusal == null) throw StateError(message);
    // The compiler names the file that a link leads to.
    final source = File(command[1]).resolveSymbolicLinksSync();
    return refusal.replaceFirst('$source:', '');
  }
  _checkReport(result, strict: true);
  if (!answer.accepts(_run(output, arguments, null).stdout as String)) {
    throw StateError('Unexpected SSA output for ${command[1]}');
  }
  return null;
}

(List<List<int>>, List<_Sample>) _buildTimes(
  String timer,
  List<List<String>> builds, {
  required bool strict,
}) {
  final times = [for (final _ in builds) <_Reading>[]];
  final order = List.generate(12, (n) {
    final row = benchOrder(n, 3);
    // Preserve the three-way schedule. Each compiler occupies each position
    // three times, and every ordered pair is adjacent three times.
    if (builds.length == 4) row.insert(const [0, 3, 2, 1][n % 4], 3);
    return row;
  });
  for (var n = -1; n < order.length; n++) {
    for (final i in n < 0 ? [0, 1, 2] : order[n]) {
      final result = _run(timer, builds[i], null);
      if (i != 1) _checkReport(result, strict: strict);
      if (n >= 0) times[i].add(_nativeSample(result.stderr as String));
    }
  }
  return (order, times.map(_Sample.new).toList());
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
