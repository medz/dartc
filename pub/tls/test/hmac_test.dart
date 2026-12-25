import 'package:test/test.dart';
import 'package:tls/src/hash.dart';
import 'package:tls/src/hmac.dart';

import 'support/vectors.dart';

void main() {
  for (final (name, hash, digest) in [
    (
      'sha256',
      Sha256.new,
      '2d201cfa61d1bf95e6f5d07d96634b4a348b31e8eaa277ad7c8d09677b7a743f',
    ),
    (
      'sha384',
      Sha512.sha384,
      '28b9776e979dd755d852ca471043ea6cedce8b15f7a28abdf6ea9efd982b43c0',
    ),
    (
      'sha512',
      Sha512.new,
      'b6c90477bdb4a6fc8ee3d1f7b2c0b69a8dfffab34718abaa6cabd71cc2ba1207',
    ),
  ]) {
    test('HMAC with $name', () {
      for (final vector in wycheproof('hmac_$name', digest)) {
        final code = Hmac(hash, field(vector, 'key'))
            .of([field(vector, 'msg')])
            .sublist(0, (vector['tagSize'] as int) ~/ 8);
        expect(
          hexOf(code) == vector['tag'],
          vector['result'] == 'valid',
          reason: '${vector['tcId']}: ${vector['comment']}',
        );
      }
    });
  }

  for (final (name, hash, digest) in [
    (
      'sha256',
      Sha256.new,
      'bb2b462a38b251cb52a2aede706d6d4b62b26864f4e80c95497507ddb07c5f1e',
    ),
    (
      'sha384',
      Sha512.sha384,
      '69ff6ea3657bb9c1b8cdffbbb4e7832353d08fd15c0d9997b03f7a6b180e3678',
    ),
    (
      'sha512',
      Sha512.new,
      'bb9a21f4e86041caf5d7792b030349f8ff289087f195b2fbc0fc0afc39deca6f',
    ),
  ]) {
    test('HKDF with $name', () {
      for (final vector in wycheproof('hkdf_$name', digest)) {
        String expand() => hexOf(
          hkdfExpand(
            hash,
            hkdfExtract(hash, field(vector, 'salt'), field(vector, 'ikm')),
            field(vector, 'info'),
            vector['size'] as int,
          ),
        );
        final reason = '${vector['tcId']}: ${vector['comment']}';
        if (vector['result'] == 'valid') {
          expect(expand(), vector['okm'], reason: reason);
        } else {
          expect(expand, throwsRangeError, reason: reason);
        }
      }
    });
  }

  test('a key serves for many codes, each of parts', () {
    final hmac = Hmac(Sha256.new, bytesOf('00010203'));
    final whole = hexOf(hmac.of([bytesOf('040506070809')]));
    expect(
      hexOf(hmac.of([bytesOf('0405'), bytesOf(''), bytesOf('06070809')])),
      whole,
    );
    expect(hexOf(hmac.of([bytesOf('040506070809')])), whole);
  });
}
