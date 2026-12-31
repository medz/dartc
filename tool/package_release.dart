/// Tells the published package which release it belongs to: its version and the
/// checksums of the files that it downloads.
///
///     dart tool/package_release.dart <version> <SHA256SUMS>
library;

import 'dart:io';

void main(List<String> arguments) {
  final [version, sums] = arguments;
  final file = File('pub/dartc/lib/src/release.dart');
  final text = file.readAsStringSync();
  const noVersion = "const version = '';";
  const noSums = 'const checksums = <String, String>{};';
  if (!text.contains(noVersion) || !text.contains(noSums)) {
    throw StateError('${file.path} belongs to a release already.');
  }
  final line = RegExp(r'^([0-9a-f]{64})  dartc-(\w+)\.gz$', multiLine: true);
  final entries = [
    for (final match in line.allMatches(File(sums).readAsStringSync()))
      "  '${match[2]}':\n      '${match[1]}',\n",
  ];
  if (entries.length != 6) {
    throw StateError('$sums names ${entries.length} of 6 files.');
  }
  file.writeAsStringSync(
    text
        .replaceFirst(noVersion, "const version = '$version';")
        .replaceFirst(
          noSums,
          'const checksums = <String, String>{\n${entries.join()}};',
        ),
  );
}
