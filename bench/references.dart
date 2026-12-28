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
    _compareReferences(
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
String Function(String) _sources(String notes, Directory directory) {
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
/// that dartc does not support yet leaves the native controls to measure.
void _fromNotes(String base, String notes) {
  final target = _target();
  final directory = Directory.systemTemp.createTempSync('dartc-probe-');
  try {
    String path(String name) => '${directory.path}/$name';
    final extract = _sources(notes, directory);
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
    final build = ['${_repository()}/build/dartc', 'build', source];
    print('\n### $name\n');
    final refusal = _probe(build, program, arguments, answer);
    print(refusal ?? 'target=$target');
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
    if (asm != null) {
      // The assembly replaces the hot functions of a kernel that marks them,
      // and otherwise all of it.
      final shared = File(kernel).readAsStringSync().contains('HOT ');
      _buildControl(
        [
          caller,
          asm,
          if (shared) ...['-DASSEMBLY', kernel],
          ...links,
        ],
        include,
        path('assembly'),
      );
    }
    for (final (arguments, expected) in cases) {
      if (cases.length > 1) print('\n#### ${arguments.join(' ')}\n');
      _compareReferences(
        base,
        program,
        path('c'),
        asm == null ? null : path('assembly'),
        expected,
        arguments: arguments,
        options: const [],
        refusal: refusal,
      );
    }
  } finally {
    directory.deleteSync(recursive: true);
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
        .where((s) => s.contains('not supported yet:'))
        .firstOrNull;
    if (refusal == null) throw StateError(message);
    // The compiler names the file that a link leads to.
    final source = File(command[1]).resolveSymbolicLinksSync();
    return refusal.replaceFirst('$source:', '');
  }
  if (!answer.accepts(_run(output, arguments, null).stdout as String)) {
    throw StateError('Unexpected output for ${command[1]}');
  }
  return null;
}
