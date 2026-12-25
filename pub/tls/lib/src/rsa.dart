/// Signatures with RSA of [RFC 8017](https://www.rfc-editor.org/rfc/rfc8017).
library;

import 'dart:typed_data';

import 'hash.dart';
import 'public_number.dart';

/// A public key, which holds nothing secret.
final class RsaKey._(
  final BigInt _modulus,
  final BigInt _exponent,
  final int _length,
) {
  /// The key of the two numbers, each from its highest byte that is not zero.
  /// Null if the modulus has less than 2,048 bits or more than 8,192, or if the
  /// exponent has more than 32 bits, with which a signature would take long.
  static RsaKey? of(Uint8List modulus, Uint8List exponent) {
    final length = modulus.length;
    if (length < 256 || length > 1024 || modulus[0] == 0) return null;
    if (length == 256 && modulus[0] < 128) return null;
    if (modulus.last.isEven || exponent.isEmpty) return null;
    if (exponent.length > 4 || exponent.last.isEven) return null;
    if (exponent[0] == 0) return null;
    // With an exponent of one, everybody could sign.
    if (exponent.length == 1 && exponent[0] == 1) return null;
    return ._(numberOf(modulus), numberOf(exponent), length);
  }

  /// Whether [signature] is one of PKCS #1 v1.5 for data whose digest by SHA-256,
  /// SHA-384 or SHA-512 is [digest].
  bool verify(Uint8List digest, Uint8List signature) {
    final signed = _open(signature);
    if (signed == null) return false;
    // All of it is known, so nothing has to be read.
    final length = digest.length, start = signed.length - length - 19;
    final expected = Uint8List(signed.length)
      ..[1] = 1
      ..fillRange(2, start - 1, 255)
      ..setAll(start, [
        // The identifier of the hash is its place from SHA-256.
        ...[0x30, 17 + length, 0x30, 13, 6, 9, 0x60, 0x86, 0x48, 1, 0x65, 3, 4],
        ...[2, length ~/ 16 - 1, 5, 0, 4, length],
        ...digest,
      ]);
    return _areEqual(signed, expected);
  }

  /// Whether [signature] is one of PSS for data with the [digest] that [hash]
  /// gives, which also makes the mask, and with a salt as long as the digest.
  bool verifyPss(Hash Function() hash, Uint8List digest, Uint8List signature) {
    final signed = _open(signature);
    if (signed == null) return false;
    // What is signed has one bit less than the modulus.
    final bits = _modulus.bitLength - 1;
    final start = signed.length - (bits + 7 >> 3), length = digest.length;
    if (start == 1 && signed[0] != 0) return false;
    final end = signed.length - length - 1;
    final top = 0xff >> (-bits & 7);
    if (signed.last != 0xbc || signed[start] > top) return false;
    final sum = Uint8List.sublistView(signed, end, end + length);
    // The rest is hidden by digests of the sum and a number that counts them.
    final count = Uint8List(4);
    for (var i = start; i < end; i += length) {
      final mask =
          (hash()
                ..add(sum)
                ..add(count))
              .close();
      for (var j = 0; j < length && i + j < end; j++) {
        signed[i + j] ^= mask[j];
      }
      count[3]++;
    }
    signed[start] &= top;
    // Zeros, a one and the salt.
    final salt = end - length;
    for (var i = start; i < salt - 1; i++) {
      if (signed[i] != 0) return false;
    }
    if (signed[salt - 1] != 1) return false;
    final expected = hash()
      ..add(Uint8List(8))
      ..add(digest)
      ..add(Uint8List.sublistView(signed, salt, end));
    return _areEqual(sum, expected.close());
  }

  /// What [signature] was made of, as long as the modulus, or null if it is no
  /// number below the modulus of that length.
  Uint8List? _open(Uint8List signature) {
    if (signature.length != _length) return null;
    final number = numberOf(signature);
    return number < _modulus
        ? bytesOf(number.modPow(_exponent, _modulus), _length)
        : null;
  }
}

/// Whether [a] and [b] of the same length are equal. The time tells it.
bool _areEqual(Uint8List a, Uint8List b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
