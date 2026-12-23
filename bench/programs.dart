import 'dart:io';

/// The programs in [directory], in name order, with their arguments.
List<({String name, Uri uri, List<String> arguments})> benchPrograms(
  Uri directory,
) {
  final files =
      Directory.fromUri(directory)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  return [
    for (final file in files)
      (
        name: file.uri.pathSegments.last.replaceFirst('.dart', ''),
        uri: file.uri,
        arguments: programArguments(file),
      ),
  ];
}

/// What the first `// Arguments:` line of [program] names.
List<String> programArguments(File program) => argumentLines(program).first;

/// What each `// Arguments:` line of [program] names, or nothing once.
List<List<String>> argumentLines(File program) {
  final lines = RegExp(
    r'^// Arguments: (.*)$',
    multiLine: true,
  ).allMatches(program.readAsStringSync());
  return [
    for (final line in lines) line[1]!.split(' '),
    if (lines.isEmpty) const [],
  ];
}
