/// Test vectors that others publish, and how to write bytes in a test.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tls/src/hash.dart';

/// The bytes of the hexadecimal digits [text].
Uint8List bytesOf(String text) => Uint8List.fromList([
  for (var i = 0; i < text.length; i += 2)
    int.parse(text.substring(i, i + 2), radix: 16),
]);

/// [bytes] as hexadecimal digits.
String hexOf(List<int> bytes) =>
    [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')].join();

/// The commit of https://github.com/C2SP/wycheproof that the vectors are of.
const _revision = 'cb2308fa39a7451e03405ef4796d62dc9924d82d';

/// The vectors of `testvectors_v1/`[name]`_test.json` in Wycheproof, whose
/// SHA-256 digest is [digest], each with what its group says. The first use
/// fetches the file. Without it the test fails, and says why.
Iterable<Map<String, Object?>> wycheproof(String name, String digest) sync* {
  final file = File('.dart_tool/wycheproof/$digest.json');
  if (!file.existsSync()) {
    // Suites that run together may fetch the same file.
    file.parent.createSync(recursive: true);
    final fetched = '${file.path}.$pid';
    _fetch('testvectors_v1/${name}_test.json', fetched);
    File(fetched).renameSync(file.path);
  }
  final bytes = file.readAsBytesSync();
  final found = hexOf((Sha256()..add(bytes)).close());
  if (found != digest) {
    file.deleteSync();
    throw StateError('The vectors $name have the digest $found, not $digest');
  }
  final json = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
  for (final group in json['testGroups'] as List<Object?>) {
    final shared = group as Map<String, Object?>;
    for (final vector in shared['tests'] as List<Object?>) {
      yield {...shared, ...vector as Map<String, Object?>};
    }
  }
}

/// Writes the file at [path] of Wycheproof to [output].
void _fetch(String path, String output) {
  final url =
      'https://raw.githubusercontent.com/C2SP/wycheproof/$_revision/$path';
  final fetched = Process.runSync('curl', [
    '--silent',
    '--show-error',
    '--fail',
    '--location',
    '--retry',
    '5',
    '--retry-all-errors',
    // Each try starts the file again. A pipe would keep what a failed one sent.
    '--output',
    output,
    url,
  ]);
  if (fetched.exitCode != 0) {
    throw StateError(
      'The vectors could not be downloaded, so this test has checked nothing. '
      '$url: ${fetched.stderr}',
    );
  }
}

/// The bytes that [vector] gives for [name].
Uint8List field(Map<String, Object?> vector, String name) =>
    bytesOf(vector[name] as String);
