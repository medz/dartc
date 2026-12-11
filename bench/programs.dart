import 'dart:io';

/// The programs in [directory], in name order, with the
/// arguments a `// Arguments:` line at the top of each names.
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
        arguments: [
          ...?RegExp(
            r'^// Arguments: (.*)$',
            multiLine: true,
          ).firstMatch(file.readAsStringSync())?[1]?.split(' '),
        ],
      ),
  ];
}
