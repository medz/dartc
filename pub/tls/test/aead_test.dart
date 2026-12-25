import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/aead.dart';
import 'package:tls/src/aes_gcm_lanes.dart';
import 'package:tls/src/aes_gcm_words.dart';
import 'package:tls/src/chacha20_poly1305.dart';
import 'package:tls/src/hash.dart';

import 'support/instructions.dart';
import 'support/vectors.dart';

/// Each cipher: its name in Wycheproof, the digest of that file, the bits of
/// its key, and the digest of what it makes of [_texts].
final _ciphers = [
  (
    ChaCha20Poly1305.new,
    'chacha20_poly1305',
    'fe61d25f90e1bde4461d00eafe61049e5f29bd999f36b766df9cda90906ad53d',
    256,
    'a3e79814dd7c4c893bc855ae1a7a9ff94f2bd12ddae5b24deeef4b1dabe07761',
  ),
  for (final cipher in [AesGcmOfWords.new, if (runsLanes) AesGcmOfLanes.new])
    for (final (keyBits, digest) in [
      (128, 'ebbf0ba54dd2faed3d7ae8fa066c5a77582bd74f57b2ebaec6eb0a1371464eb4'),
      (256, '64c80ef23b461bcaaaa6ee80f41952bb562052fbdaac2c5320d91c9252e62226'),
    ])
      (
        cipher,
        'aes_gcm',
        '985e5ecc172e181eaf49e89508b9470dcf478002eb7e8559c707eb42dc97dfe7',
        keyBits,
        digest,
      ),
];

/// Texts that end anywhere in a block, and one that fills a record.
final _texts = [
  for (final length in [for (var i = 0; i < 200; i++) i, 16384])
    Uint8List.fromList([for (var i = 0; i < length; i++) 7 * i]),
];

void main() {
  for (final (cipher, name, digest, keyBits, sealedDigest) in _ciphers) {
    test('$name with $keyBits bits', () {
      final vectors = wycheproof(name, digest).where(
        (vector) => vector['keySize'] == keyBits && vector['ivSize'] == 96,
      );
      expect(vectors, isNotEmpty);
      for (final vector in vectors) {
        final aead = cipher(field(vector, 'key'));
        final nonce = field(vector, 'iv'), additional = field(vector, 'aad');
        final text = vector['msg'] as String;
        final sealed = '${vector['ct']}${vector['tag']}';
        final valid = vector['result'] == 'valid';
        final reason = '${vector['tcId']}: ${vector['comment']}';
        final made = aead.seal(nonce, additional, bytesOf(text));
        expect(hexOf(made) == sealed, valid, reason: reason);
        final opened = aead.open(nonce, additional, bytesOf(sealed));
        expect(
          opened == null ? null : hexOf(opened),
          valid ? text : null,
          reason: reason,
        );
      }
    });

    test('$name with $keyBits bits seals texts of any length', () {
      final aead = cipher(
        Uint8List.fromList([for (var i = 0; i < keyBits ~/ 8; i++) i]),
      );
      final all = Sha256();
      for (final text in _texts) {
        final nonce = Uint8List(Aead.nonceBytes)
          ..fillRange(0, Aead.nonceBytes, text.length);
        final additional = Uint8List.sublistView(text, 0, text.length % 40);
        final sealed = aead.seal(nonce, additional, text);
        all.add(sealed);
        // Within a longer list, as where a record arrives.
        final among = Uint8List(sealed.length + 8)..setAll(5, sealed);
        final part = Uint8List.sublistView(among, 5, 5 + sealed.length);
        expect(aead.open(nonce, additional, part), text);
        among[5 + text.length ~/ 2] ^= 1;
        expect(aead.open(nonce, additional, part), isNull);
      }
      // Computed with OpenSSL.
      expect(hexOf(all.close()), sealedDigest);
      expect(aead.open(Uint8List(12), Uint8List(0), Uint8List(15)), isNull);
    });

    test('$name with $keyBits bits needs a whole key and nonce', () {
      final none = Uint8List(0), key = Uint8List(keyBits ~/ 8);
      expect(() => cipher(Uint8List(key.length + 1)), throwsArgumentError);
      expect(() => cipher(Uint8List(key.length - 1)), throwsArgumentError);
      final aead = cipher(key), nonce = Uint8List(Aead.nonceBytes);
      expect(() => aead.seal(none, none, none), throwsArgumentError);
      expect(() => aead.open(none, none, key), throwsArgumentError);
      aead.clear();
      expect(() => aead.seal(nonce, none, none), throwsStateError);
      expect(() => aead.open(nonce, none, key), throwsStateError);
    });
  }
}
