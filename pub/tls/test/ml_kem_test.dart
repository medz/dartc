import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/keccak.dart';
import 'package:tls/src/ml_kem.dart';

import 'support/vectors.dart';

void main() {
  test('SHA-3 and SHAKE of a short text', () {
    // The examples of NIST for FIPS 202.
    final text = Uint8List.fromList('abc'.codeUnits);
    for (final (sponge, digest) in [
      (
        Sponge.sha3x256(),
        '3a985da74fe225b2045c172d6bd390bd855f086e3e9d525b46bfe24511431532',
      ),
      (
        Sponge.sha3x512(),
        'b751850b1a57168a5693cd924b6b096e08f621827444f70d884f5d0240d2712e'
            '10e116e9192af3c91a7ec57647e3934057340b4cf408d5a56592f8274eec53f0',
      ),
    ]) {
      expect(hexOf((sponge..add(text)).read(digest.length ~/ 2)), digest);
    }
    expect(
      hexOf(Sponge.shake128().read(32)),
      '7f9c2ba4e88f827d616045507605853ed73b8093f6efbc88eb1a6eacfa66ef26',
    );
    expect(
      hexOf(Sponge.shake256().read(32)),
      '46b9dd2b0ba88d13233b3feb743eeb243fcd52ea62b81b82b50c27646ed5762f',
    );
  });

  test('keys follow from their seeds', () {
    for (final vector in wycheproof(
      'mlkem_768_keygen_seed',
      'fde5abe284396f4cb3c4610b90d680f0b57782e94c3365c97aee59e24881ebe4',
    )) {
      final key = MlKemKey(bytesOf(vector['seed']! as String));
      expect(hexOf(key.public), vector['ek'], reason: '${vector['tcId']}');
    }
  });

  test('a secret is for one key', () {
    for (final vector in wycheproof(
      'mlkem_768_encaps',
      '9d4381f94c40853bba430245b94968b7390d9175aacd9f1ae4e250a71c78b713',
    )) {
      final sealed = sealFor(
        bytesOf(vector['ek']! as String),
        bytesOf(vector['m']! as String),
      );
      final isValid = vector['result'] == 'valid';
      expect(
        sealed == null ? null : [hexOf(sealed.$1), hexOf(sealed.$2)],
        isValid ? [vector['K'], vector['c']] : null,
        reason: '${vector['tcId']}',
      );
    }
  });

  test('a key opens what is for it, and gives nonsense for the rest', () {
    for (final vector in wycheproof(
      'mlkem_768',
      'c59c067ae794c343df575dd90f6f7458f51881b11a22d6e9d8677c8d9ee21e90',
    )) {
      final seed = bytesOf(vector['seed']! as String);
      final sealed = bytesOf(vector['c']! as String);
      final isWhole = seed.length == 64 && sealed.length == sealedBytes;
      if (!isWhole) {
        expect(vector['result'], 'invalid', reason: '${vector['tcId']}');
        continue;
      }
      expect(
        hexOf(MlKemKey(seed).open(sealed)),
        vector['K'],
        reason: '${vector['tcId']}',
      );
    }
  });
}
