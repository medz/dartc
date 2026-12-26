/// How a connection hides what it sends.
library;

import 'dart:typed_data';

import 'aead.dart';
import 'aes_gcm.dart';
import 'chacha20_poly1305.dart';
import 'curve.dart';
import 'hash.dart';

/// A cipher and the length of its keys.
enum Cipher(final int keyBytes, final Aead Function(Uint8List key) use) {
  chaCha20(32, ChaCha20Poly1305.new),
  aes128(16, AesGcm.new),
  aes256(32, AesGcm.new),
}

/// Who may sign the key exchange of TLS 1.2.
enum Signer() {
  rsa,
  curve;

  /// The one with a key of [curve], or of RSA if that is null.
  static Signer of(Curve? curve) => curve == null ? rsa : Signer.curve;
}

/// The cipher and the hash of a connection, by their number. The first is what
/// a client likes most: without instructions for AES, ChaCha20 is faster.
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
  rsaAes256(0xc030, .aes256, Sha512.sha384, .rsa),
}
