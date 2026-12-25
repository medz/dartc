/// Arithmetic modulo the primes of the curves P-256 and P-384.
library;

import 'dart:typed_data';

import 'multiply_high.dart';

/// The bits of a limb, and the greatest one.
const _bits = 52, _limb = (1 << _bits) - 1;

/// The remainders modulo a prime below 2^(8 [bytes]).
///
/// A number is a list of [size] limbs without signs, of which limb `i` counts
/// 2^(52 i). A remainder is in the form of Montgomery, which is `R` =
/// 2^(52 [size]) times as much, and is not always the least.
///
/// Below, p stands for 2^(8 [bytes]), and the last limb has the four bits or more
/// that `R` has beyond that. [multiply] takes numbers whose limbs have at most 56
/// bits. If they are below a p and b p, the result is below (a b / 16 + 1) p. A
/// result of [settle] is hardly above 2 p. Neither has a limb above 2^52 but for
/// the last.
abstract base class PrimeField(
  final Uint8List _prime,
  final Uint8List _entering,
) {
  /// The length of a number.
  int get bytes => _prime.length;

  /// The number of limbs.
  int get size;

  late final Int64List _limbs = _read(_prime);

  /// The bits of the last limb of the prime.
  late final int _topBits = 8 * bytes - _bits * (size - 1);

  /// Four times the prime with 53 bits or more in each limb but the last, so
  /// that a number less a result has no limb below zero with this added.
  late final Int64List fourTimes = _spread();

  /// The square of `R`.
  late final Int64List _square = _read(_entering);

  /// The remainder one.
  late final Int64List one = enter(Uint8List(bytes)..[bytes - 1] = 1);

  Int64List _spread() {
    final result = Int64List(size);
    for (var i = 0; i < size; i++) {
      result[i] = 4 * _limbs[i];
      if (i > 0) result[i] -= 4;
      if (i < size - 1) result[i] += 4 << _bits;
    }
    return result;
  }

  /// Writes the remainder of [a] times [b] to [out], which may be one of them.
  void multiply(Int64List out, Int64List a, Int64List b);

  /// The remainder of the number below the prime that [number] gives from the
  /// highest byte.
  Int64List enter(Uint8List number) {
    final result = _read(number);
    multiply(result, result, _square);
    return result;
  }

  /// The limbs of the number that [number] gives from the highest byte.
  Int64List _read(Uint8List number) {
    final limbs = Int64List(size);
    var bits = 0, held = 0, limb = 0;
    for (var i = number.length - 1; i >= 0; i--) {
      final byte = number[i];
      bits |= byte << held;
      held += 8;
      if (held < _bits) continue;
      limbs[limb++] = bits & _limb;
      held -= _bits;
      bits = byte >> 8 - held;
    }
    if (limb < size) limbs[limb] = bits;
    return limbs;
  }

  /// The least number of the remainder [a], from the highest byte.
  Uint8List leave(Int64List a) {
    final result = Int64List(size)..[0] = 1;
    // This is at most the prime.
    multiply(result, result, a);
    subtract(result, 1);
    subtract(result, result[size - 1] >> 63);
    final number = Uint8List(bytes);
    var bits = 0, held = 0, limb = 0;
    for (var i = bytes - 1; i >= 0; i--) {
      if (held < 8) {
        final next = limb < size ? result[limb++] : 0;
        number[i] = bits | next << held;
        bits = next >> 8 - held;
        held += _bits - 8;
      } else {
        number[i] = bits;
        bits >>= 8;
        held -= 8;
      }
    }
    result.fillRange(0, size, 0);
    return number;
  }

  /// Brings the sum [a] of a few numbers, whose limbs were just added and may be
  /// below zero, to one that is above zero and below 2^(8 [bytes] + 1), or
  /// hardly more.
  void settle(Int64List a) {
    subtract(a, 0);
    subtract(a, (a[size - 1] >> _topBits) - 1);
  }

  /// Subtracts the prime [times], which may be below zero, from [a], and
  /// carries.
  void subtract(Int64List a, int times) {
    final last = size - 1;
    var carry = 0;
    for (var i = 0; i < last; i++) {
      carry += a[i] - times * _limbs[i];
      a[i] = carry & _limb;
      carry >>= _bits;
    }
    a[last] += carry - times * _limbs[last];
  }

  /// The remainder that gives one when it is multiplied by [a]: [a] to the power
  /// of the prime less two.
  Int64List invert(Int64List a) {
    final powers = [Int64List.fromList(one), Int64List.fromList(a)];
    for (var i = 2; i < 16; i++) {
      powers.add(Int64List(size));
      multiply(powers[i], powers[i - 1], a);
    }
    final result = Int64List.fromList(one);
    for (var i = 0; i < 2 * bytes; i++) {
      for (var j = 0; j < 4; j++) {
        multiply(result, result, result);
      }
      final byte = _prime[i >> 1] - (i >> 1 == bytes - 1 ? 2 : 0);
      multiply(result, result, powers[byte >> 4 * (~i & 1) & 15]);
    }
    for (final power in powers) {
      power.fillRange(0, size, 0);
    }
    return result;
  }

  /// Whether [a] is zero, where [a] is below twice the prime, as the result of
  /// [multiply] is if one factor is below twice the prime and the other below
  /// eight times that. The time tells it.
  bool isZero(Int64List a) {
    var bits = 0, others = 0;
    for (var i = 0; i < size; i++) {
      bits |= a[i];
      others |= a[i] ^ _limbs[i];
    }
    return bits == 0 || others == 0;
  }

  /// Whether [number] from the highest byte is below the prime. The time tells
  /// it.
  bool isBelow(Uint8List number) {
    for (var i = 0; i < bytes; i++) {
      if (number[i] != _prime[i]) return number[i] < _prime[i];
    }
    return false;
  }

  /// Forgets the last product.
  void clear() {}
}

/// Adds the product of [a] and [b] to a number that is [high] times 2^52 and
/// [low], where the low part takes 52 bits of the product. The two have at most
/// 58 bits, so that with the 12 bits they are moved by, the parts of the product
/// are the halves of 128 bits.
@pragma('vm:prefer-inline')
(int, int) _plusProduct(int low, int high, int a, int b) {
  final x = a << 6, y = b << 6;
  return (low + (x * y >>> 12), high + multiplyHigh(x, y));
}

/// 2^256 − 2^224 + 2^192 + 2^96 − 1.
final class Prime256(super._prime, super._entering) extends PrimeField {
  @override
  int get size => 5;

  @override
  void multiply(Int64List out, Int64List a, Int64List b) {
    final a0 = a[0], a1 = a[1], a2 = a[2], a3 = a[3], a4 = a[4];
    final b0 = b[0], b1 = b[1], b2 = b[2], b3 = b[3], b4 = b[4];
    // The lowest limb of the prime and one is zero, so the lowest limb of the
    // number so far is how often the prime is added.
    var (low, high) = _plusProduct(0, 0, a0, b0);
    final m0 = low & _limb;
    (low, high) = _plusProduct(high + (low >>> _bits), 0, a0, b1);
    (low, high) = _plusProduct(low, high, a1, b0);
    low += m0 << 44 & _limb;
    final m1 = low & _limb;
    (low, high) = _plusProduct(high + (low >>> _bits), 0, a0, b2);
    (low, high) = _plusProduct(low, high, a1, b1);
    (low, high) = _plusProduct(low, high, a2, b0);
    low += (m0 >>> 8) + (m1 << 44 & _limb);
    final m2 = low & _limb;
    (low, high) = _plusProduct(high + (low >>> _bits), 0, a0, b3);
    (low, high) = _plusProduct(low, high, a1, b2);
    (low, high) = _plusProduct(low, high, a2, b1);
    (low, high) = _plusProduct(low, high, a3, b0);
    low += (m1 >>> 8) + (m2 << 44 & _limb) + (m0 << 36 & _limb);
    final m3 = low & _limb;
    (low, high) = _plusProduct(high + (low >>> _bits), 0, a0, b4);
    (low, high) = _plusProduct(low, high, a1, b3);
    (low, high) = _plusProduct(low, high, a2, b2);
    (low, high) = _plusProduct(low, high, a3, b1);
    (low, high) = _plusProduct(low, high, a4, b0);
    (low, high) = _plusProduct(low, high, m0, _top);
    low += (m2 >>> 8) + (m3 << 44 & _limb) + (m0 >>> 16) + (m1 << 36 & _limb);
    final m4 = low & _limb;
    (low, high) = _plusProduct(high + (low >>> _bits), 0, a1, b4);
    (low, high) = _plusProduct(low, high, a2, b3);
    (low, high) = _plusProduct(low, high, a3, b2);
    (low, high) = _plusProduct(low, high, a4, b1);
    (low, high) = _plusProduct(low, high, m1, _top);
    low += (m3 >>> 8) + (m4 << 44 & _limb) + (m1 >>> 16) + (m2 << 36 & _limb);
    out[0] = low & _limb;
    (low, high) = _plusProduct(high + (low >>> _bits), 0, a2, b4);
    (low, high) = _plusProduct(low, high, a3, b3);
    (low, high) = _plusProduct(low, high, a4, b2);
    (low, high) = _plusProduct(low, high, m2, _top);
    low += (m4 >>> 8) + (m2 >>> 16) + (m3 << 36 & _limb);
    out[1] = low & _limb;
    (low, high) = _plusProduct(high + (low >>> _bits), 0, a3, b4);
    (low, high) = _plusProduct(low, high, a4, b3);
    (low, high) = _plusProduct(low, high, m3, _top);
    low += (m3 >>> 16) + (m4 << 36 & _limb);
    out[2] = low & _limb;
    (low, high) = _plusProduct(high + (low >>> _bits), 0, a4, b4);
    (low, high) = _plusProduct(low, high, m4, _top);
    low += m4 >>> 16;
    out[3] = low & _limb;
    out[4] = high + (low >>> _bits);
  }

  /// The highest limb of the prime.
  static const _top = 0xffffffff0000;
}

/// 2^384 − 2^128 − 2^96 + 2^32 − 1.
final class Prime384(super._prime, super._entering) extends PrimeField {
  @override
  int get size => 8;

  final _product = Int64List(16);

  @override
  void multiply(Int64List out, Int64List a, Int64List b) {
    final product = _product;
    var below = 0;
    for (var k = 0; k < 15; k++) {
      var low = below, high = 0;
      for (var i = k < 8 ? 0 : k - 7; i <= (k < 8 ? k : 7); i++) {
        (low, high) = _plusProduct(low, high, a[i], b[k - i]);
      }
      product[k] = low;
      below = high;
    }
    product[15] = below;
    for (var i = 0; i < 8; i++) {
      // The prime times m makes the lowest limb zero.
      final limb = product[i], m = limb * 0x100000001 & _limb;
      product[i + 1] +=
          (limb - m + (m << 32 & _limb) >> _bits) +
          (m >>> 20) -
          (m << 44 & _limb);
      product[i + 2] -= (m >>> 8) + (m << 24 & _limb);
      product[i + 3] -= m >>> 28;
      product[i + 7] += m << 20 & _limb;
      product[i + 8] += m >>> 32;
    }
    var carry = 0;
    for (var i = 0; i < 7; i++) {
      carry += product[8 + i];
      out[i] = carry & _limb;
      carry >>= _bits;
    }
    out[7] = carry + product[15];
  }

  @override
  void clear() => _product.fillRange(0, 16, 0);
}
