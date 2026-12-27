/// Test vectors that others publish, and how to write bytes in a test.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tls/src/hash.dart';

/// The number that [bytes] give from the highest.
BigInt numberOf(List<int> bytes) =>
    bytes.fold(.zero, (number, byte) => number << 8 | .from(byte));

/// The bytes of the hexadecimal digits [text].
Uint8List bytesOf(String text) => Uint8List.fromList([
  for (var i = 0; i < text.length; i += 2)
    int.parse(text.substring(i, i + 2), radix: 16),
]);

/// [bytes] as hexadecimal digits.
String hexOf(List<int> bytes) =>
    [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')].join();

/// The commits of https://github.com/C2SP/wycheproof and of
/// https://github.com/C2SP/x509-limbo that the vectors are of, and those of
/// https://github.com/usnistgov/ACVP-Server and
/// https://github.com/google/boringssl.
const _wycheproof = 'cb2308fa39a7451e03405ef4796d62dc9924d82d';
const _limbo = '815c1fbd1e84768bfb7d4b830f358a3e234a0901';
const _acvp = '3adf0837732eab0f801b387692b2db2166687208';
const _boringssl = '9ad24e37bd811266de61a78e96e79b115c74ce1a';

/// The vectors of `testvectors_v1/`[name]`_test.json` in Wycheproof, whose
/// SHA-256 digest is [digest], each with what its group says.
Iterable<Map<String, Object?>> wycheproof(String name, String digest) sync* {
  yield* _grouped(
    'C2SP/wycheproof/$_wycheproof/testvectors_v1/${name}_test.json',
    digest,
  );
}

/// The vectors of NIST for the keys of TLS 1.2.
Iterable<Map<String, Object?>> keysOfTls12() => _grouped(
  'usnistgov/ACVP-Server/$_acvp/gen-val/json-files/TLS-v1.2-KDF-RFC7627/'
      'internalProjection.json',
  '1e07e391505f5ffd8ae3a2f533f56ba516e5a73ee39f8fcc51b7b408fe88a016',
);

/// The vectors of the file at [path], each with what its group says.
Iterable<Map<String, Object?>> _grouped(String path, String digest) sync* {
  for (final group in _vectors(path, digest)['testGroups'] as List<Object?>) {
    final shared = group as Map<String, Object?>;
    for (final vector in shared['tests'] as List<Object?>) {
      yield {...shared, ...vector as Map<String, Object?>};
    }
  }
}

/// The chains of certificates of x509-limbo, which include those of BetterTLS.
List<Map<String, Object?>> limbo() =>
    (_vectors(
              'C2SP/x509-limbo/$_limbo/limbo.json',
              '5251fb2c621b3d3e46fb2ed618ee4a93097751479eb2d234306d487d99fac540',
            )['testcases']
            as List<Object?>)
        .cast();

/// The bytes of [certificates] as x509-limbo writes them.
List<Uint8List> certificatesOf(Object? certificates) => [
  for (final text in certificates as List<Object?>)
    base64.decode(
      (text as String)
          .split('\n')
          .where((line) => !line.startsWith('-'))
          .join(),
    ),
];

/// The file of PKCS #12 with that [name] in BoringSSL.
Uint8List bundle(String name, String digest) =>
    _file('google/boringssl/$_boringssl/crypto/pkcs8/test/$name.p12', digest);

Map<String, Object?> _vectors(String path, String digest) =>
    jsonDecode(utf8.decode(_file(path, digest))) as Map<String, Object?>;

/// The file at [path] of GitHub, whose SHA-256 digest is [digest]. The first use
/// fetches it. Without it the test fails, and says why.
Uint8List _file(String path, String digest) {
  final file = File('.dart_tool/vectors/$digest');
  if (!file.existsSync()) {
    // Suites that run together may fetch the same file, also in one process.
    file.parent.createSync(recursive: true);
    final own = file.parent.createTempSync();
    try {
      _fetch(path, '${own.path}/fetched');
      File('${own.path}/fetched').renameSync(file.path);
    } finally {
      own.deleteSync(recursive: true);
    }
  }
  final bytes = file.readAsBytesSync();
  final found = hexOf((Sha256()..add(bytes)).close());
  if (found != digest) {
    file.deleteSync();
    throw StateError('The vectors $path have the digest $found, not $digest');
  }
  return bytes;
}

/// Writes the file at [path] of GitHub to [output].
void _fetch(String path, String output) {
  final url = 'https://raw.githubusercontent.com/$path';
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
