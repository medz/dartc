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
    const options = ['--require-ssa', '--report-backend'];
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
