import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/curve.dart';
import 'package:tls/src/failure.dart';
import 'package:tls/src/hash.dart';
import 'package:tls/src/prime_field.dart';
import 'package:tls/src/public_key.dart';

import 'support/vectors.dart';

void main() {
  _testExamples();
  test('a prime of any size is computed with', _testPrimes);
  final files = _Files(Directory.systemTemp.createTempSync('tls-keys-'));
  tearDownAll(() => files._work.deleteSync(recursive: true));
  _testWithOpenSsl(files);
  test(
    'a key whose numbers do not fit makes no signature',
    () => _testWrongNumbers(files),
  );
  test('what is no key throws a failure', () => _testDamaged(files));
}

/// Where the command `openssl` works.
final class _Files(final Directory _work) {
  void openssl(String arguments) {
    final run = Process.runSync(
      'openssl',
      arguments.split(' '),
      workingDirectory: _work.path,
    );
    expect(run.exitCode, 0, reason: '$arguments: ${run.stderr}');
  }

  Uint8List read(String name) => File('${_work.path}/$name').readAsBytesSync();
  void write(String name, List<int> bytes) =>
      File('${_work.path}/$name').writeAsBytesSync(bytes);
}

void _testExamples() {
  // RFC 6979, A.2.5 and A.2.6, for the text `sample`.
  for (final (name, curve, key, hash, r, s) in [
    (
      'P-256 and SHA-256',
      Curve.p256,
      'c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721',
      Sha256.new,
      'efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3716',
      'f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda8',
    ),
    (
      'P-256 and SHA-512',
      Curve.p256,
      'c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721',
      Sha512.new,
      '8496a60b5e9b47c825488827e0495b0e3fa109ec4568fd3f8d1097678eb97f00',
      '2362ab1adbe2b8adf9cb9edab740ea6049c028114f2460f96554f61fae3302fe',
    ),
    (
      'P-384 and SHA-256',
      Curve.p384,
      '6b9d3dad2e1b8c1c05b19875b6659f4de23c3b667bf297ba9aa47740787137d8'
          '96d5724e4c70a825f872c9ea60d2edf5',
      Sha256.new,
      '21b13d1e013c7fa1392d03c5f99af8b30c570c6f98d4ea8e354b63a21d3daa33'
          'bde1e888e63355d92fa2b3c36d8fb2cd',
      'f3aa443fb107745bf4bd77cb3891674632068a10ca67e3d45db2266fa7d1feeb'
          'efdc63eccd1ac42ec0cb8668a4fa0ab0',
    ),
    (
      'P-384 and SHA-384',
      Curve.p384,
      '6b9d3dad2e1b8c1c05b19875b6659f4de23c3b667bf297ba9aa47740787137d8'
          '96d5724e4c70a825f872c9ea60d2edf5',
      Sha512.sha384,
      '94edbb92a5ecb8aad4736e56c691916b3f88140666ce9fa73d64c4ea95ad133c'
          '81a648152e44acf96e36dd1e80fabe46',
      '99ef4aeb15f178cea1fe40db2603138f130e740a19624526203b6351d0a3a94f'
          'a329c145786e679e7b82c71a38628ac8',
    ),
  ]) {
    test('the signature of RFC 6979 with $name', () {
      final digest = (hash()..add('sample'.codeUnits.asBytes)).close();
      final (first, second) = curve.sign(
        bytesOf(key),
        hash,
        digest,
        Uint8List(0),
      );
      expect((hexOf(first), hexOf(second)), (r, s));
    });
  }
}

void _testPrimes() {
  final random = Random(1);
  for (final bytes in [32, 48, 128, 192, 256, 512, 1024]) {
    for (final byte in [1, 15, 128, 255]) {
      for (var i = 0; i < 8; i++) {
        Uint8List some(int count) => switch (i) {
          0 => Uint8List(count)..fillRange(0, count, 255),
          1 => Uint8List(count),
          _ => Uint8List.fromList([
            for (var i = 0; i < count; i++) random.nextInt(256),
          ]),
        };
        // It is no prime, which only an inverse needs.
        final modulus = some(bytes)
          ..[0] = byte
          ..[bytes - 1] |= 1;
        final field = AnyModulus(modulus), m = numberOf(modulus);
        final a = some(bytes), b = some(bytes), exponent = some(9);
        final x = field.enter(a), y = field.enter(b);
        expect(numberOf(field.leave(x)), numberOf(a) % m);
        expect(
          numberOf(field.leave(field.power(x, exponent))),
          numberOf(a).modPow(numberOf(exponent), m),
        );
        final power = random.nextInt(1 << 32) | 3;
        expect(
          numberOf(field.publicPower(b, power)),
          numberOf(b).modPow(.from(power), m),
        );
        field.multiply(x, x, y);
        expect(numberOf(field.leave(x)), numberOf(a) * numberOf(b) % m);
        if (byte < 128) continue;
        final secret = SecretPrime(modulus), both = some(2 * bytes);
        final z = secret.enterDouble(both);
        expect(numberOf(secret.leave(z)), numberOf(both) % m);
        expect(numberOf(secret.multiplyAdd(b, modulus)), m * numberOf(b) + m);
      }
    }
  }
}

void _testWithOpenSsl(_Files files) {
  final _Files(:openssl, :read, :write) = files;
  for (final (kind, algorithms) in [
    for (final bits in [2048, 3072, 4096])
      (
        'RSA -pkeyopt rsa_keygen_bits:$bits',
        {
          'pkcs1': SignatureAlgorithm(.pkcs1, Sha256.new),
          'pss': SignatureAlgorithm(.pss, Sha256.new),
        },
      ),
    for (final curve in ['P-256', 'P-384'])
      (
        'EC -pkeyopt ec_paramgen_curve:$curve',
        {'ecdsa': SignatureAlgorithm(.ecdsa, Sha256.new)},
      ),
  ]) {
    test('OpenSSL takes signatures of a key of $kind', () {
      openssl('genpkey -algorithm $kind -outform DER -out key8');
      openssl('pkey -in key8 -inform DER -traditional -outform DER -out key1');
      openssl('pkey -in key8 -inform DER -pubout -out public.pem');
      openssl('pkey -in key8 -inform DER -pubout -outform DER -out public');
      final public = PublicKey.of(read('public'))!;
      final text = Uint8List.fromList('what is signed'.codeUnits);
      write('text', text);
      for (final file in ['key1', 'key8']) {
        final key = PrivateKey.of(read(file));
        expect(key.curve, public.curve);
        for (final MapEntry(key: scheme, value: algorithm)
            in algorithms.entries) {
          final signature = key.sign(algorithm, text, Random(1));
          expect(public.verify(algorithm, text, signature), isTrue);
          write('signature', signature);
          openssl(
            'dgst -sha256 -verify public.pem -signature signature '
            '${scheme == 'pss' ? '-sigopt rsa_padding_mode:pss '
                      '-sigopt rsa_pss_saltlen:digest ' : ''}text',
          );
        }
      }
    });
  }
}

void _testWrongNumbers(_Files files) {
  final _Files(:openssl, :read) = files;
  openssl(
    'genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -outform DER '
    '-out key8',
  );
  final bytes = read('key8');
  // The last byte is that of the last number.
  bytes[bytes.length - 1] ^= 1;
  final key = PrivateKey.of(bytes);
  expect(
    () => key.sign(.new(.pss, Sha256.new), Uint8List(1), Random(1)),
    throwsA(isA<TlsFailure>()),
  );
}

void _testDamaged(_Files files) {
  final _Files(:openssl, :read) = files;
  openssl(
    'genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -outform DER '
    '-out key8',
  );
  openssl(
    'genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-521 -outform DER '
    '-out other',
  );
  openssl('genpkey -algorithm ED25519 -outform DER -out edwards');
  openssl('genrsa -out weak.pem 1024');
  openssl('pkey -in weak.pem -outform DER -out weak');
  for (final name in ['other', 'edwards', 'weak']) {
    expect(() => PrivateKey.of(read(name)), throwsA(isA<TlsFailure>()));
  }
  final bytes = read('key8'), random = Random(1);
  for (var i = 0; i < 2000; i++) {
    final damaged = Uint8List.fromList(bytes)
      ..[random.nextInt(bytes.length)] = random.nextInt(256);
    final end = i.isEven ? bytes.length : random.nextInt(bytes.length);
    try {
      PrivateKey.of(Uint8List.sublistView(damaged, 0, end));
    } on TlsFailure {
      // That is what it should be.
    }
  }
}

extension on List<int> {
  Uint8List get asBytes => Uint8List.fromList(this);
}
