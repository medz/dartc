/// Arithmetic modulo a large odd number, for signatures and for the curves of
/// NIST.
library;

import 'dart:typed_data';

/// The bits of a limb, and the greatest one.
const _bits = 26, _limb = (1 << _bits) - 1;

/// What the next limb counts, as a multiple of a limb.
const _radix = 67108864.0;

/// The remainders modulo an odd number of at most 8,192 bits.
///
/// A number is a list of [size] limbs, of which limb `i` counts 2^(26 i). A
/// remainder is in the form of Montgomery, which is `R` = 2^(26 [size]) times as
/// much, and is not always the least: what [multiply] gives is above minus the
/// modulus and below twice the modulus. The modulus is below `R` / 4.
///
/// [multiply] also takes sums of remainders whose limbs were just added. The
/// least and the greatest limb of the one factor times that of the other, times
/// [size], has to stay within 2^61, and so do the products of the reduction,
/// which take half of that for a modulus of 8,192 bits.
base class Modulus(final Uint8List bytes) {
  final Int64List _limbs = _read(bytes, _sizeFor(8 * bytes.length));

  /// What gives minus one when it is multiplied by the modulus, modulo 2^26.
  late final int _inverse = _negativeInverse(_limbs[0]);

  /// Room for a product.
  late final _product = Int64List(2 * size);

  /// The number of limbs.
  int get size => _limbs.length;

  /// The remainder one.
  late final Int64List one = enter(Uint8List(1)..[0] = 1);

  /// Writes the remainder of [a] times [b] to [out], which may be one of them.
  void multiply(Int64List out, Int64List a, Int64List b) {
    final product = _product;
    _multiply(product, a, b);
    reduce(product);
    var carry = 0;
    final last = out.length - 1;
    for (var i = 0; i < last; i++) {
      carry += product[last + 1 + i];
      out[i] = carry & _limb;
      carry >>= _bits;
    }
    out[last] = product[2 * last + 1] + carry;
  }

  /// Adds multiples of the modulus to [product] that make its lower half zero,
  /// or would if the carries of its limbs went on. The upper half is then the
  /// product divided by `R`.
  void reduce(Int64List product) {
    final m = _limbs, size = m.length, first = m[0], second = m[1];
    // Two limbs at once. The last one of an odd number of limbs is alone.
    for (var i = 0; i < size; i += 2) {
      final low = product[i];
      final x = (low & _limb) * _inverse & _limb;
      final next = product[i + 1] + (low + x * first >> _bits) + x * second;
      final y = i + 1 < size ? (next & _limb) * _inverse & _limb : 0;
      var before = 0;
      for (var j = 0; j < size; j++) {
        final limb = m[j];
        product[i + j] += x * limb + y * before;
        before = limb;
      }
      product[i + size] += y * before;
      product[i + 1] += product[i] >> _bits;
      if (i + 1 < size) product[i + 2] += product[i + 1] >> _bits;
    }
  }

  /// [base] multiplied by itself as often as [exponent] says, whose bytes start
  /// with the highest. The time tells the exponent.
  Int64List power(Int64List base, Uint8List exponent) {
    final result = Int64List(size);
    var started = false;
    for (final byte in exponent) {
      for (var bit = 7; bit >= 0; bit--) {
        if (started) multiply(result, result, result);
        if (byte >> bit & 1 == 0) continue;
        started ? multiply(result, result, base) : result.setAll(0, base);
        started = true;
      }
    }
    if (!started) result.setAll(0, one);
    return result;
  }

  /// The remainder of the number that [bytes] give from the highest. The time
  /// tells the number.
  Int64List enter(Uint8List bytes) {
    final m = _limbs, result = Int64List(size);
    var last = size - 1;
    while (m[last] == 0) {
      last--;
    }
    // Three limbs have the 53 bits that a double holds, so the quotient is at
    // most one too large or too small.
    double top(Int64List a) =>
        (a[last] * _radix + a[last - 1]) * _radix + a[last - 2];
    final divisor = top(m);
    void append(int limb) {
      final quotient = (top(result) * _radix / divisor).floor();
      var carry = limb - quotient * m[0];
      for (var i = 0; i < last; i++) {
        final next = result[i];
        result[i] = carry & _limb;
        carry = (carry >> _bits) + next - quotient * m[i + 1];
      }
      result[last] = carry + (result[last] << _bits);
    }

    final limbs = _read(bytes, _sizeFor(8 * bytes.length));
    for (var i = limbs.length - 1; i >= 0; i--) {
      append(limbs[i]);
    }
    for (var i = 0; i < size; i++) {
      append(0);
    }
    return result;
  }

  /// The least number from zero of the remainder [a], in [length] bytes from the
  /// highest.
  Uint8List leave(Int64List a, int length) {
    final result = Int64List(size)..[0] = 1;
    multiply(result, result, a);
    // It is above minus the modulus and below twice the modulus.
    subtract(result, result[size - 1] >> 63);
    subtract(result, 1);
    subtract(result, result[size - 1] >> 63);
    final bytes = Uint8List(length);
    var bits = 0, held = 0, limb = 0;
    for (var i = length - 1; i >= 0; i--) {
      if (held < 8) {
        bits |= result[limb++] << held;
        held += _bits;
      }
      bytes[i] = bits;
      bits >>= 8;
      held -= 8;
    }
    result.fillRange(0, size, 0);
    return bytes;
  }

  /// Subtracts the modulus [times], which may be below zero, from [a], and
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

  /// Forgets the last product.
  void clear() => _product.fillRange(0, _product.length, 0);
}

/// How many limbs hold numbers of [bits] bits and two more. [_multiply] takes
/// five at once.
int _sizeFor(int bits) {
  var size = 5;
  while (size * _bits < bits + 2) {
    size += 5;
  }
  return size;
}

/// The number that [bytes] give from the highest, in [size] limbs.
Int64List _read(Uint8List bytes, int size) {
  final limbs = Int64List(size);
  var bits = 0, held = 0, limb = 0;
  for (var i = bytes.length - 1; i >= 0; i--) {
    bits |= bytes[i] << held;
    held += 8;
    if (held >= _bits) {
      limbs[limb++] = bits & _limb;
      bits >>= _bits;
      held -= _bits;
    }
  }
  if (held > 0) limbs[limb] = bits;
  return limbs;
}

/// What gives minus one when it is multiplied by the odd number [x], modulo
/// 2^26.
int _negativeInverse(int x) {
  // Each step doubles the number of right bits, of which there are three first.
  var inverse = x;
  for (var bits = 3; bits < _bits; bits *= 2) {
    inverse = inverse * (2 - x * inverse) & _limb;
  }
  return -inverse & _limb;
}

/// Writes [a] times [b] to [out], without carries.
void _multiply(Int64List out, Int64List a, Int64List b) {
  final size = a.length;
  out.fillRange(0, out.length, 0);
  for (var i = 0; i < size; i += 5) {
    final a0 = a[i], a1 = a[i + 1], a2 = a[i + 2], a3 = a[i + 3];
    final a4 = a[i + 4];
    // The limbs of [b] before the current one.
    var b1 = 0, b2 = 0, b3 = 0, b4 = 0;
    for (var j = 0; j < size; j++) {
      final b0 = b[j];
      out[i + j] += a0 * b0 + a1 * b1 + a2 * b2 + a3 * b3 + a4 * b4;
      b4 = b3;
      b3 = b2;
      b2 = b1;
      b1 = b0;
    }
    final at = i + size;
    out[at] += a1 * b1 + a2 * b2 + a3 * b3 + a4 * b4;
    out[at + 1] += a2 * b1 + a3 * b2 + a4 * b3;
    out[at + 2] += a3 * b1 + a4 * b2;
    out[at + 3] += a4 * b1;
  }
}

/// Whether [a] is below [b] of the same length. The time tells them.
bool isBelow(Uint8List a, Uint8List b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return a[i] < b[i];
  }
  return false;
}

/// Whether [a] and [b] of the same length are equal. The time tells it.
bool areEqual(Uint8List a, Uint8List b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
