/// How a connection hides what it sends.
library;

import 'dart:math';
import 'dart:typed_data';

import 'aead.dart';
import 'aes_gcm.dart';
import 'chacha20_poly1305.dart';
import 'compact.dart';
import 'curve.dart';
import 'hash.dart';

/// A cipher and the length of its keys.
enum Cipher(final int keyBytes, final Aead Function(Uint8List key) use) {
  chaCha20(32, isCompact ? _leftOut : ChaCha20Poly1305.new),
  aes128(16, AesGcm.new),
  aes256(32, AesGcm.new);

  static Aead _leftOut(Uint8List key) =>
      throw StateError('This program is built without ChaCha20.');
}

/// Who may sign the key exchange of TLS 1.2.
enum Signer() {
  rsa,
  curve;

  /// The one with a key of [curve], or of RSA if that is null.
  static Signer of(Curve? curve) => curve == null ? rsa : Signer.curve;
}

/// The cipher and the hash of a connection, by their number.
enum CipherSuite(
  final int code,
  final Cipher cipher,
  final Hash Function() hash, [

  /// Null in TLS 1.3, where the suite says nothing of it.
  final Signer? signer,
]) {
  chaCha20(0x1303, .chaCha20, Sha256.new),
  aes128(0x1301, .aes128, Sha256.new),
  aes256(0x1302, .aes256, Sha512.sha384),

  // Those of TLS 1.2, all with a key exchange on a curve.
  curveChaCha20(0xcca9, .chaCha20, Sha256.new, .curve),
  rsaChaCha20(0xcca8, .chaCha20, Sha256.new, .rsa),
  curveAes128(0xc02b, .aes128, Sha256.new, .curve),
  rsaAes128(0xc02f, .aes128, Sha256.new, .rsa),
  curveAes256(0xc02c, .aes256, Sha512.sha384, .curve),
  rsaAes256(0xc030, .aes256, Sha512.sha384, .rsa);

  /// Those that this program has, from the one that a side likes most. The faster cipher comes
  /// first: with instructions for AES that is AES, and otherwise ChaCha20.
  static final List<CipherSuite> liked = () {
    final ciphers = isCompact
        ? const <Cipher>[.aes128, .aes256]
        : _isAesFaster()
        ? const <Cipher>[.aes128, .chaCha20, .aes256]
        : Cipher.values;
    return [
      for (final isOld in const [false, true])
        for (final cipher in ciphers)
          for (final suite in values)
            if (suite.cipher == cipher && (suite.signer != null) == isOld)
              suite,
    ];
  }();
}

/// Tries both ciphers, since neither the processor nor the compiler says what it
/// knows. That takes less than a tenth of a millisecond once compiled.
bool _isAesFaster() {
  const length = 1024;
  final nonce = Uint8List(Aead.nonceBytes), watch = Stopwatch()..start();
  final buffer = Uint8List(Aead.roomFor(length));
  // Something else may interrupt one try, and the first can take longer.
  int timeOf(Cipher cipher) {
    final aead = cipher.use(Uint8List(cipher.keyBytes));
    var least = 1 << 40;
    for (var i = 0; i < 3; i++) {
      buffer.fillRange(length, buffer.length, 0);
      final start = watch.elapsedTicks;
      aead.sealIn(nonce, nonce, buffer, length);
      least = min(least, watch.elapsedTicks - start);
    }
    return least;
  }

  // Where both take about as long, chance should not choose.
  return 3 * timeOf(.aes128) < 2 * timeOf(.chaCha20);
}
