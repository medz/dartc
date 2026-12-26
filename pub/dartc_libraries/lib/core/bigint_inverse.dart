part of 'core.dart';

/// The number whose product with [value] is one modulo [modulus], or null if
/// there is none. [value] is less than [modulus].
///
/// This is Euclid's algorithm with the method of Lehmer: the highest bits of
/// both numbers decide many steps, which then are one combination of the
/// numbers. See Knuth, The Art of Computer Programming, 4.5.2.
_BigInt? _inverse(_BigInt value, _BigInt modulus) {
  // Each remainder is its factor times [value], modulo [modulus]. The factors
  // take turns in their signs, and these are their magnitudes.
  var a = modulus, b = value, u = _BigInt.zero, v = _BigInt.one;
  var isOdd = false;
  while (b._used != 0) {
    final bits = a.bitLength, shift = bits > 63 ? bits - 63 : 0;
    var x = _bitsAt(a, shift), y = _bitsAt(b, shift);
    // After some steps the numbers are p * a - q * b and s * b - r * a, or the
    // negations of that after an odd number of them. The first x is always
    // s * x + q * y, so no factor outgrows it.
    var p = 1, q = 0, r = 0, s = 1, turned = false;
    while (y != 0) {
      final digit = x ~/ y, rest = x - digit * y;
      final nextR = p + digit * r, nextS = q + digit * s;
      // The bits below can change x and y by less than their factors. The step
      // is right if the remainder is still from zero up to the one before.
      if (shift > 0 && (rest < nextS || y - rest < s + nextS)) break;
      x = y;
      y = rest;
      p = r;
      q = s;
      r = nextR;
      s = nextS;
      turned = !turned;
    }
    if (q == 0) {
      final (quotient, rest) = a._divide(b);
      (a, b) = (b, rest);
      (u, v) = (v, u + quotient * v);
      isOdd = !isOdd;
      continue;
    }
    (a, b) = turned
        ? (_difference(b, q, a, p), _difference(a, r, b, s))
        : (_difference(a, p, b, q), _difference(b, s, a, r));
    (u, v) = (_combination(u, p, v, q), _combination(u, r, v, s));
    isOdd ^= turned;
  }
  return a == _BigInt.one ? u._withSign(!isOdd) % modulus : null;
}

/// 63 bits of [value] from bit [shift] on, above which it has none.
int _bitsAt(_BigInt value, int shift) {
  final digits = value._digits, at = shift >> 6, used = value._used;
  if (at >= used) return 0;
  final low = digits[at] >>> (shift & 63);
  return shift & 63 == 0 || at + 1 == used
      ? low
      : low | digits[at + 1] << (-shift & 63);
}

/// `a * p - b * q`, which is not negative.
_BigInt _difference(_BigInt a, int p, _BigInt b, int q) {
  final out = _multiple(a, p, b._used), n = b._used;
  if (_subtractProduct(out, 0, b._digits, n, q)) {
    for (var i = n + 1; out[i]-- == 0; i++) {}
  }
  return _BigInt(false, out.length, out);
}

/// `a * p + b * q`, for factors below 2^63.
_BigInt _combination(_BigInt a, int p, _BigInt b, int q) {
  final out = _multiple(a, p, b._used), n = b._used;
  var carry = _multiplyAdd(out, 0, b._digits, n, q);
  for (var i = n; carry != 0; i++) {
    final sum = out[i] + carry;
    carry = _carryOf(sum, carry);
    out[i] = sum;
  }
  return _BigInt(false, out.length, out);
}

/// `a * p` with a digit more than it and a number of [n] digits have.
_Digits _multiple(_BigInt a, int p, int n) {
  final m = a._used, out = _Digits((m > n ? m : n) + 1);
  out[m] = _multiplyAdd(out, 0, a._digits, m, p);
  return out;
}
