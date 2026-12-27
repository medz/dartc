/// Signatures with RSA of [RFC 8017](https://www.rfc-editor.org/rfc/rfc8017).
library;

import 'dart:typed_data';

import 'failure.dart';
import 'hash.dart';
import 'prime_field.dart';

/// A public key, which holds nothing secret.
final class RsaKey._(final AnyModulus _modulus, final int _exponent) {
  int get _length => _modulus.bytes;

  /// The key of the two numbers, each from its highest byte that is not zero.
  /// Null if the modulus has less than 2,048 bits or more than 8,192, or if the
  /// exponent has more than 32 bits, with which a signature would take long. It
  /// keeps [modulus].
  static RsaKey? of(Uint8List modulus, Uint8List exponent) {
    final length = modulus.length;
    if (length < 256 || length > 1024 || modulus[0] == 0) return null;
    if (length == 256 && modulus[0] < 128) return null;
    if (modulus.last.isEven || exponent.isEmpty) return null;
    if (exponent.length > 4 || exponent.last.isEven) return null;
    if (exponent[0] == 0) return null;
    // With an exponent of one, everybody could sign.
    if (exponent.length == 1 && exponent[0] == 1) return null;
    var power = 0;
    for (final byte in exponent) {
      power = power << 8 | byte;
    }
    return ._(AnyModulus(modulus), power);
  }

  /// Whether [signature] is one of PKCS #1 v1.5 for data whose digest by SHA-256,
  /// SHA-384 or SHA-512 is [digest].
  bool verify(Uint8List digest, Uint8List signature) {
    final signed = _open(signature);
    // All of it is known, so nothing has to be read.
    return signed != null && _areEqual(signed, _padded(digest));
  }

  /// What a signature of PKCS #1 v1.5 is made of.
  Uint8List _padded(Uint8List digest) {
    final length = digest.length, start = _length - length - 19;
    return Uint8List(_length)
      ..[1] = 1
      ..fillRange(2, start - 1, 255)
      ..setAll(start, [
        // The identifier of the hash is its place from SHA-256.
        ...[0x30, 17 + length, 0x30, 13, 6, 9, 0x60, 0x86, 0x48, 1, 0x65, 3, 4],
        ...[2, length ~/ 16 - 1, 5, 0, 4, length],
        ...digest,
      ]);
  }

  /// Whether [signature] is one of PSS for data with the [digest] that [hash]
  /// gives, which also makes the mask, and with a salt as long as the digest.
  bool verifyPss(Hash Function() hash, Uint8List digest, Uint8List signature) {
    final signed = _open(signature);
    if (signed == null) return false;
    // What is signed has one bit less than the modulus.
    final bits = _modulus.length - 1;
    final start = signed.length - (bits + 7 >> 3), length = digest.length;
    if (start == 1 && signed[0] != 0) return false;
    final end = signed.length - length - 1;
    final top = 0xff >> (-bits & 7);
    if (signed.last != 0xbc || signed[start] > top) return false;
    final sum = Uint8List.sublistView(signed, end, end + length);
    _mask(hash, sum, Uint8List.sublistView(signed, start, end));
    signed[start] &= top;
    // Zeros, a one and the salt.
    final salt = end - length;
    for (var i = start; i < salt - 1; i++) {
      if (signed[i] != 0) return false;
    }
    if (signed[salt - 1] != 1) return false;
    final expected = _sum(
      hash,
      digest,
      Uint8List.sublistView(signed, salt, end),
    );
    return _areEqual(sum, expected);
  }

  static Uint8List _sum(
    Hash Function() hash,
    Uint8List digest,
    Uint8List salt,
  ) =>
      (hash()
            ..add(Uint8List(8))
            ..add(digest)
            ..add(salt))
          .close();

  /// Hides [part], or shows it again, by digests of [sum] and a number that
  /// counts them.
  static void _mask(Hash Function() hash, Uint8List sum, Uint8List part) {
    final count = Uint8List(4), length = sum.length;
    for (var i = 0; i < part.length; i += length) {
      final mask =
          (hash()
                ..add(sum)
                ..add(count))
              .close();
      for (var j = 0; j < length && i + j < part.length; j++) {
        part[i + j] ^= mask[j];
      }
      count[3]++;
    }
  }

  /// What a signature of PSS is made of.
  Uint8List _paddedPss(Hash Function() hash, Uint8List digest, Uint8List salt) {
    final sum = _sum(hash, digest, salt), length = _length;
    final end = length - sum.length - 1;
    final padded = Uint8List(length)
      ..[end - salt.length - 1] = 1
      ..setAll(end - salt.length, salt)
      ..setAll(end, sum)
      ..[length - 1] = 0xbc;
    // What is signed has one bit less than the modulus, which fills its bytes.
    _mask(hash, sum, Uint8List.sublistView(padded, 0, end));
    padded[0] &= 0x7f;
    return padded;
  }

  /// What [signature] was made of, as long as the modulus, or null if it is no
  /// number below the modulus of that length.
  Uint8List? _open(Uint8List signature) {
    final n = _modulus;
    if (signature.length != n.bytes || !n.isBelow(signature)) return null;
    return n.publicPower(signature, _exponent);
  }
}

/// A private key. The time that a signature takes tells only how long it is.
final class RsaPrivateKey._(
  final RsaKey _public,
  final SecretPrime _p,
  final SecretPrime _q,

  /// The private exponents for each prime.
  final Uint8List _forP,
  final Uint8List _forQ,

  /// What gives one modulo the first prime when it is multiplied by the second.
  final Uint8List _inverse,
) {
  /// The key of the numbers of RFC 8017, 3.2, each from its highest byte that is
  /// not zero, which it copies. Null if [RsaKey.of] has none, or if the primes
  /// are not both half as long as the modulus.
  static RsaPrivateKey? of(
    Uint8List modulus,
    Uint8List exponent, {
    required Uint8List p,
    required Uint8List q,
    required Uint8List forP,
    required Uint8List forQ,
    required Uint8List inverse,
  }) {
    final length = p.length;
    final public = RsaKey.of(.fromList(modulus), .fromList(exponent));
    if (public == null || modulus[0] < 128) return null;
    if (2 * length != modulus.length || q.length != length) return null;
    Uint8List padded(Uint8List number) =>
        Uint8List(length)..setAll(length - number.length, number);
    for (final number in [forP, forQ, inverse]) {
      if (number.length > length) return null;
    }
    return ._(
      public,
      SecretPrime(padded(p)),
      SecretPrime(padded(q)),
      padded(forP),
      padded(forQ),
      padded(inverse),
    );
  }

  /// A signature of PKCS #1 v1.5 for data whose digest by SHA-256, SHA-384 or
  /// SHA-512 is [digest].
  Uint8List sign(Uint8List digest) => _sign(_public._padded(digest));

  /// A signature of PSS for data with the [digest] that [hash] gives, with
  /// [salt], which is as long.
  Uint8List signPss(Hash Function() hash, Uint8List digest, Uint8List salt) =>
      _sign(_public._paddedPss(hash, digest, salt));

  /// The power of the [padded] number to the private exponent, by way of its
  /// remainders for each prime. RFC 8017, 5.2.1
  Uint8List _sign(Uint8List padded) {
    final p = _p, q = _q;
    final ofP = p.enterDouble(padded), ofQ = q.enterDouble(padded);
    final first = p.power(ofP, _forP), second = q.power(ofQ, _forQ);
    final rest = q.leave(second), other = p.enter(rest);
    final factor = p.enter(_inverse);
    for (var i = 0; i < p.size; i++) {
      first[i] += p.fourTimes[i] - other[i];
    }
    p.subtract(first, 0);
    p.multiply(first, first, factor);
    final times = p.leave(first), signature = q.multiplyAdd(times, rest);
    for (final used in [ofP, ofQ, first, second, other, factor]) {
      used.fillRange(0, used.length, 0);
    }
    for (final used in [rest, times]) {
      used.fillRange(0, used.length, 0);
    }
    p.clear();
    q.clear();
    // One that is wrong, for whatever reason, would tell the primes.
    // https://www.rfc-editor.org/rfc/rfc9846#appendix-E.8
    final opened = _public._open(signature);
    if (opened != null && _areEqual(opened, padded)) return signature;
    throw const TlsFailure(
      .internalError,
      'The numbers of the private key do not fit each other.',
    );
  }
}

/// Whether [a] and [b] of the same length are equal. The time tells it.
bool _areEqual(Uint8List a, Uint8List b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
