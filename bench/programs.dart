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

/// What the `// Arguments:` line of [program] names.
List<String> programArguments(File program) => [
  ...?RegExp(
    r'^// Arguments: (.*)$',
    multiLine: true,
  ).firstMatch(program.readAsStringSync())?[1]?.split(' '),
];
