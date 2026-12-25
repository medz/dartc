import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/x25519.dart';

import 'support/vectors.dart';

void main() {
  test('the vectors of Wycheproof', () {
    const digest =
        '35c3f5231cf25cc640b524d403461deee9e49441d5d915a3a25b2c8ff5adbe7d';
    for (final vector in wycheproof('x25519', digest)) {
      final secret = x25519Secret(
        field(vector, 'private'),
        field(vector, 'public'),
      );
      final shared = vector['shared'] as String;
      expect(
        secret == null ? '00' * 32 : hexOf(secret),
        shared,
        reason: '${vector['tcId']}: ${vector['comment']}',
      );
      expect(
        secret == null,
        (vector['flags'] as List<Object?>).contains('ZeroSharedSecret'),
      );
    }
  });

  // https://www.rfc-editor.org/rfc/rfc7748#section-6.1
  test('two sides share a secret', () {
    final alice = bytesOf(
      '77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a',
    );
    final bob = bytesOf(
      '5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb',
    );
    final a = x25519PublicKey(alice), b = x25519PublicKey(bob);
    expect(
      hexOf(a),
      '8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a',
    );
    expect(
      hexOf(b),
      'de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f',
    );
    const secret =
        '4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742';
    expect(hexOf(x25519Secret(alice, b)!), secret);
    expect(hexOf(x25519Secret(bob, a)!), secret);
  });

  test('a key has 32 bytes', () {
    final key = Uint8List(32);
    for (final length in [0, 31, 33]) {
      expect(x25519Secret(key, Uint8List(length)), isNull);
      expect(() => x25519PublicKey(Uint8List(length)), throwsArgumentError);
    }
  });

  // https://www.rfc-editor.org/rfc/rfc7748#section-5.2
  test('a result is the key for the next one', () {
    var key = Uint8List(32)..[0] = 9, point = key;
    for (var i = 1; i <= 1000; i++) {
      final next = x25519Secret(key, point)!;
      point = key;
      key = next;
      if (i == 1) {
        expect(
          hexOf(key),
          '422c8e7a6227d7bca1350b3e2bb7279f7897b87bb6854b783c60e80311ae3079',
        );
      }
    }
    expect(
      hexOf(key),
      '684cf59ba83309552800ef566f2f4d3c1c3887c49360e3875f2eb94d99532c51',
    );
  });
}
