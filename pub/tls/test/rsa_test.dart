import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/hash.dart';
import 'package:tls/src/rsa.dart';

import 'support/vectors.dart';

void main() {
  // The hash of each file.
  for (final (name, digest, hash) in [
    (
      '2048_sha256',
      '94a917b01ff50fb874cfc05bf29b4af44868d944a6558201cf18380da93fb393',
      Sha256.new,
    ),
    (
      '3072_sha384',
      '73499ee649d8fb703b3f0f455fa36f7682fde677c590a736958ebce05ab27dae',
      Sha512.sha384,
    ),
    (
      '4096_sha512',
      '9d6e67b1eb0d7040db411835238efd20e9302399a258bdff82de3f38e0f2855a',
      Sha512.new,
    ),
    (
      '8192_sha256',
      '86df4075b4ce5954726abfa00cc19ebe8b608d6d99094d5e123d6a3a86568bd9',
      Sha256.new,
    ),
  ]) {
    test('the vectors of Wycheproof for PKCS #1 with $name', () {
      for (final vector in wycheproof('rsa_signature_$name', digest)) {
        expect(
          _key(vector).verify(_digest(hash, vector), field(vector, 'sig')),
          vector['result'] == 'valid',
          reason: '${vector['tcId']}: ${vector['comment']}',
        );
      }
    });
  }

  for (final (name, digest, hash) in [
    (
      '2048_sha256_mgf1_32',
      '7f6efafc160f4816b96cbf1c12188a31051d7e3f001e27505d9edb5f2a0e325c',
      Sha256.new,
    ),
    (
      '2048_sha384_mgf1_48',
      '66d464778b0b2f683a1d1a20e94f77e9472b8cc393b45f423fa08a48e677063c',
      Sha512.sha384,
    ),
    (
      '4096_sha512_mgf1_64',
      'c93ceaa56a190c9fd4707441c5c6a75839f108202d88aec891697f9623042547',
      Sha512.new,
    ),
  ]) {
    test('the vectors of Wycheproof for PSS with $name', () {
      for (final vector in wycheproof('rsa_pss_$name', digest)) {
        final digest = _digest(hash, vector), signature = field(vector, 'sig');
        expect(
          _key(vector).verifyPss(hash, digest, signature),
          vector['result'] == 'valid',
          reason: '${vector['tcId']}: ${vector['comment']}',
        );
      }
    });
  }

  test('a key has a range', () {
    final modulus = bytesOf('ff' * 256), exponent = bytesOf('010001');
    expect(RsaKey.of(modulus, exponent), isNotNull);
    for (final (modulus, exponent) in [
      (Uint8List.fromList(modulus)..[0] = 127, exponent),
      (Uint8List.fromList(modulus)..[255] = 254, exponent),
      (bytesOf('ff' * 1025), exponent),
      (modulus, Uint8List(0)),
      (modulus, bytesOf('01')),
      (modulus, bytesOf('0001')),
      (modulus, bytesOf('00000001')),
      (modulus, bytesOf('02')),
      (modulus, bytesOf('0100000001')),
    ]) {
      expect(RsaKey.of(modulus, exponent), isNull);
    }
  });
}

/// The public key of [vector], whose numbers may have a zero in front.
RsaKey _key(Map<String, Object?> vector) {
  final key = vector['publicKey'] as Map<String, Object?>;
  Uint8List number(String name) {
    final bytes = field(key, name);
    return bytes[0] == 0 ? bytes.sublist(1) : bytes;
  }

  return RsaKey.of(number('modulus'), number('publicExponent'))!;
}

Uint8List _digest(Hash Function() hash, Map<String, Object?> vector) =>
    (hash()..add(field(vector, 'msg'))).close();
