/// Computes with secrets, so that `test/tls_test.dart` can compare what the
/// compiled program does for one secret with what it does for others.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:tls/src/aead.dart';
import 'package:tls/src/aes_gcm.dart';
import 'package:tls/src/chacha20_poly1305.dart';
import 'package:tls/src/curve.dart';
import 'package:tls/src/hash.dart';
import 'package:tls/src/hmac.dart';
import 'package:tls/src/key_schedule.dart';
import 'package:tls/src/ml_kem.dart';
import 'package:tls/src/prime_field.dart';
import 'package:tls/src/record.dart';
import 'package:tls/src/x25519.dart';

/// Each use of a secret, by name.
final uses = <String, List<int> Function(Uint8List secret)>{
  // What the check must find, and what it must not.
  'a branch': (secret) => secret[0] > 127 ? [secret[1] * secret[2]] : secret,
  'a rare branch': (secret) =>
      secret[0] << 16 | secret[1] << 8 | secret[2] == 0x123456 ? [1] : secret,
  'an index': (secret) => [_table[secret[0]]],
  'a division': (secret) => [secret[0] ~/ (secret[1] | 1)],
  // The library divides the length of a view by the size of its elements.
  'nothing': (secret) {
    ByteData.sublistView(secret);
    Uint8List.sublistView(Uint32List.sublistView(secret));
    return secret;
  },
  // The algorithms. Inputs that are longer than a block, and end so that the
  // length of the input needs another, go through all of a hash.
  'SHA-256': (secret) => (Sha256()..add(_fill(secret, 125))).close(),
  'SHA-384': (secret) => (Sha512.sha384()..add(_fill(secret, 250))).close(),
  'HKDF': (secret) => _derive(Sha256.new, secret),
  'HKDF with SHA-384': (secret) => _derive(Sha512.sha384, secret),
  'ChaCha20-Poly1305': (secret) => _seal(ChaCha20Poly1305(secret), secret),
  'X25519': x25519PublicKey,
  'P-256': (secret) => Curve.p256.secret(secret, _peer)!,
  // A first byte of one puts any other bytes in range.
  'public key of P-256': (secret) => Curve.p256.publicKey(secret..[0] = 1)!,
  'signature of P-256': (secret) {
    final digest = (Sha256()..add(_public)).close();
    final (r, s) = Curve.p256.sign(secret..[0] = 1, Sha256.new, digest, secret);
    return r + s;
  },
  'numbers of RSA': _useNumber,
  'numbers of P-384': (secret) {
    final number = _prime384.enter(_fill(secret, 48));
    return _prime384.leave(_prime384.power(number, secret));
  },
  // The matrix of a key follows from public bytes.
  'key of ML-KEM': (secret) => MlKemKey.of(_public, secret, _public).public,
  'sealing of ML-KEM': (secret) {
    final (key, sealed) = sealFor(_lock.public, secret)!;
    return key + sealed;
  },
  'opening of ML-KEM': (secret) =>
      MlKemKey.of(_public, secret, secret).open(_sealed),
  'AES-128-GCM': (secret) => _seal(AesGcm(secret.sublist(0, 16)), secret),
  'AES-256-GCM': (secret) => _seal(AesGcm(secret), secret),
  'opening of ChaCha20-Poly1305': (secret) =>
      _open(ChaCha20Poly1305(secret), secret),
  'opening of AES-256-GCM': (secret) => _open(AesGcm(secret), secret),
  'refusal by ChaCha20-Poly1305': (secret) =>
      _refuse(ChaCha20Poly1305(_public), secret),
  'refusal by AES-256-GCM': (secret) => _refuse(AesGcm(_public), secret),
  // The records, and where their keys come from.
  'records of TLS 1.3': (secret) => _records(
    protectionOf(.aes256, nextSecret(Sha512.sha384, _fill(secret, 48))),
    secret,
  ),
  'records of TLS 1.2': (secret) => _records(
    protections12(.rsaChaCha20, _fill(secret, 48), _public, _public).$2,
    secret,
  ),
  'secrets of TLS 1.3': (secret) {
    final schedule = KeySchedule(Sha256.new)
      ..mix(secret)
      ..mix();
    final next = schedule.derive('s ap traffic', _public);
    return finishedOf(Sha256.new, next, _public);
  },
};

/// More bytes than two digests, which follow from [secret].
Uint8List _derive(Hash Function() hash, Uint8List secret) =>
    hkdfExpand(hash, hkdfExtract(hash, _public, secret), _public, 100);

/// Seals a text made of [secret].
Uint8List _seal(Aead aead, Uint8List secret) =>
    aead.seal(Uint8List(Aead.nonceBytes), _public, _fill(secret, 150));

/// Two records that hold a text made of [secret].
List<int> _records(Protection protection, Uint8List secret) {
  final text = _fill(secret, 150);
  return [...protection.seal(23, text), ...protection.seal(22, text)];
}

/// Shows a text made of [secret] and gives its tag, without the answer whether
/// that is the right one, which is no secret.
Uint8List _open(Aead aead, Uint8List secret) {
  const length = 150;
  final text = Uint8List(192)..setAll(0, _fill(secret, length));
  final nonce = Uint8List(Aead.nonceBytes);
  final tag = aead.apply(nonce, _public, text, length, opens: true);
  return text..setAll(length, tag);
}

/// Refuses a tag of which either the first or the last byte is wrong, as
/// [secret] says.
Uint8List _refuse(Aead aead, Uint8List secret) {
  final nonce = Uint8List(Aead.nonceBytes), first = secret[0] & 1;
  final sealed = aead.seal(nonce, _public, _public);
  sealed[_public.length] ^= first;
  sealed[sealed.length - 1] ^= 1 - first;
  return Uint8List(aead.open(nonce, _public, sealed) == null ? 1 : 0);
}

final _table = Uint8List(256), _public = Uint8List(32);
final _lock = MlKemKey(Uint8List(64));
final _sealed = sealFor(_lock.public, _public)!.$2;

/// The prime of P-384.
final _prime384 = Prime384(
  Uint8List(48)
    ..fillRange(0, 48, 255)
    ..[31] = 254
    ..fillRange(36, 44, 0),
);

final _peer = Curve.p256.publicKey(Uint8List(32)..[31] = 1)!;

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
  File(result).writeAsBytesSync(uses[use]!(File(secret).readAsBytesSync()));
}

/// What a signature of RSA does with each prime, but with a shorter one, and
/// before anybody sees the result.
List<int> _useNumber(Uint8List secret) {
  final field = SecretPrime(
    Uint8List.fromList(secret)
      ..[0] |= 128
      ..[secret.length - 1] |= 1,
  );
  final number = field.enterDouble(Uint8List(64)..setAll(0, _public));
  final rest = field.leave(field.power(number, secret));
  return field.multiplyAdd(rest, secret);
}
