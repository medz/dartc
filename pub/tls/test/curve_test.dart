import 'package:test/test.dart';
import 'package:tls/src/curve.dart';
import 'package:tls/src/hash.dart';

import 'support/vectors.dart';

void main() {
  _testSignatures(
    'ecdsa_secp256r1_sha256_p1363',
    'c60de693930e386c3a5472d08081623ef8504decc54b38ac01ec6b2a2575c986',
    Curve.p256,
    Sha256.new,
  );
  _testSignatures(
    'ecdsa_secp256r1_sha512_p1363',
    '95c41daca2101540641cc13ccab128d67ad665eaf8349896434e1e6a0c5c68fc',
    Curve.p256,
    Sha512.new,
  );
  _testSignatures(
    'ecdsa_secp384r1_sha384_p1363',
    'e27344bf6daae75fa19663620883809f91c79fc4b4420eff9eae8036b34476be',
    Curve.p384,
    Sha512.sha384,
  );
  _testSignatures(
    'ecdsa_secp384r1_sha512_p1363',
    'd994c43b997760ce51c4bbae4a974bf9f9c61db2c4b0e454c3999179de7aae46',
    Curve.p384,
    Sha512.new,
  );

  test('the vectors of Wycheproof for the key exchange', () {
    const digest =
        '648f16d077caf2400d02331ca51f44744c72c799830c8d0595d0b18b6dd9f886';
    for (final vector in wycheproof('ecdh_secp256r1_ecpoint', digest)) {
      // A private key is a number, which has a zero in front if its highest bit
      // is one.
      final digits = (vector['private'] as String).padLeft(64, '0');
      final secret = Curve.p256.secret(
        bytesOf(digits.substring(digits.length - 64)),
        field(vector, 'public'),
      );
      final isUncompressed = (vector['public'] as String).startsWith('04');
      expect(
        secret == null ? null : hexOf(secret),
        vector['result'] == 'invalid' || !isUncompressed
            ? null
            : vector['shared'],
        reason: '${vector['tcId']}: ${vector['comment']}',
      );
    }
  });

  for (final curve in [Curve.p256, Curve.p384]) {
    test('two sides share a secret with ${8 * curve.bytes} bits', () {
      final alice = bytesOf('5a' * curve.bytes);
      final bob = bytesOf('${'00' * (curve.bytes - 1)}10');
      final a = curve.publicKey(alice)!, b = curve.publicKey(bob)!;
      expect(curve.secret(alice, b), curve.secret(bob, a));
    });

    test('a private key of ${8 * curve.bytes} bits is in range', () {
      expect(curve.publicKey(bytesOf('00' * curve.bytes)), isNull);
      expect(curve.publicKey(bytesOf('ff' * curve.bytes)), isNull);
      expect(curve.publicKey(bytesOf('01' * (curve.bytes - 1))), isNull);
      expect(curve.publicKey(bytesOf('01' * (curve.bytes + 1))), isNull);
      expect(
        curve.publicKey(bytesOf('${'00' * (curve.bytes - 1)}01')),
        isNotNull,
      );
    });
  }
}

/// Tests the signatures of the file [name] of Wycheproof with [digest].
void _testSignatures(
  String name,
  String digest,
  Curve curve,
  Hash Function() hash,
) {
  test('the vectors of Wycheproof for $name', () {
    for (final vector in wycheproof(name, digest)) {
      final signer = vector['publicKey'] as Map<String, Object?>;
      final signature = field(vector, 'sig'), length = curve.bytes;
      // Splitting the two numbers is up to who reads the signature.
      final isWhole = signature.length == 2 * length;
      expect(
        isWhole &&
            curve.verify(
              field(signer, 'uncompressed'),
              (hash()..add(field(vector, 'msg'))).close(),
              signature.sublist(0, length),
              signature.sublist(length),
            ),
        vector['result'] == 'valid',
        reason: '${vector['tcId']}: ${vector['comment']}',
      );
    }
  });
}
