/// Computes with secrets, so that `test/tls_test.dart` can compare what the
/// compiled program does for one secret with what it does for others.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:tls/src/hash.dart';
import 'package:tls/src/hmac.dart';

/// Each use of a secret, by name.
final _uses = <String, List<int> Function(Uint8List secret)>{
  // What the check must find, and what it must not.
  'a branch': (secret) => secret[0] > 127 ? [secret[1] * secret[2]] : secret,
  'an index': (secret) => [_table[secret[0]]],
  'a division': (secret) => [secret[0] ~/ (secret[1] | 1)],
  'nothing': (secret) => secret,
  // The algorithms. Inputs that are longer than a block, and end so that the
  // length of the input needs another, go through all of a hash.
  'SHA-256': (secret) => (Sha256()..add(_fill(secret, 125))).close(),
  'SHA-384': (secret) => (Sha512.sha384()..add(_fill(secret, 250))).close(),
  'HKDF': (secret) => _derive(Sha256.new, secret),
  'HKDF with SHA-384': (secret) => _derive(Sha512.sha384, secret),
};

/// More bytes than two digests, which follow from [secret].
Uint8List _derive(Hash Function() hash, Uint8List secret) =>
    hkdfExpand(hash, hkdfExtract(hash, _public, secret), _public, 100);

final _table = Uint8List(256), _public = Uint8List(32);

/// [length] bytes that repeat [secret].
Uint8List _fill(Uint8List secret, int length) {
  final bytes = Uint8List(length);
  for (var i = 0; i < length; i++) {
    bytes[i] = secret[i & secret.length - 1];
  }
  return bytes;
}

/// Reads the secret from a file and writes the result, which the system copies,
/// so nothing else that the program does may depend on it.
void main(List<String> arguments) {
  final [use, secret, result] = arguments;
  File(result).writeAsBytesSync(_uses[use]!(File(secret).readAsBytesSync()));
}
