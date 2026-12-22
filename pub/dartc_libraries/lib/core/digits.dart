part of 'core.dart';

/// Storage for digits in base 2^32.
extension type _Digits._(Bytes _bytes) {
  _Digits(int length) : _bytes = Bytes(4 * length);

  int get length => _bytes.length >> 2;
  int operator [](int index) => _bytes.getUint32(4 * index);
  void operator []=(int index, int digit) => _bytes.set32(4 * index, digit);

  void copy(int at, _Digits source, int start, int count) =>
      _bytes.copy(4 * at, source._bytes, 4 * start, 4 * count);

  void clear() => _bytes.fill(0, _bytes.length, 0);
}

/// Little-endian magnitudes in base 2^32. A magnitude is its storage and the
/// number of digits in use, so a kernel never allocates and an operand never
/// needs a zero above its last digit.

const _digitMask = 0xffffffff;

/// The number of digits below which the highest digit is not zero.
int _usedDigits(_Digits a, int length) {
  while (length > 0 && a[length - 1] == 0) {
    length--;
  }
  return length;
}

int _compareDigits(_Digits a, int m, _Digits b, int n) {
  if (m != n) return m < n ? -1 : 1;
  for (var i = m - 1; i >= 0; i--) {
    final x = a[i], y = b[i];
    if (x != y) return x < y ? -1 : 1;
  }
  return 0;
}

/// Writes `a + b` to the `m + 1` digits of [out], where `m >= n`.
void _addDigits(_Digits out, _Digits a, int m, _Digits b, int n) {
  var carry = 0;
  for (var i = 0; i < n; i++) {
    carry += a[i] + b[i];
    out[i] = carry;
    carry >>>= 32;
  }
  for (var i = n; i < m; i++) {
    carry += a[i];
    out[i] = carry;
    carry >>>= 32;
  }
  out[m] = carry;
}

/// Writes `a - b` to the `m` digits of [out], where `a >= b`.
void _subtractDigits(_Digits out, _Digits a, int m, _Digits b, int n) {
  var borrow = 0;
  for (var i = 0; i < n; i++) {
    borrow += a[i] - b[i];
    out[i] = borrow;
    borrow >>= 32;
  }
  for (var i = n; i < m; i++) {
    borrow += a[i];
    out[i] = borrow;
    borrow >>= 32;
  }
}

/// Adds `a * factor` to [out] from [at], and returns the digit carried out.
///
/// The largest sum is (2^32 - 1)^2 + 2 * (2^32 - 1) = 2^64 - 1.
int _multiplyAdd(_Digits out, int at, _Digits a, int m, int factor) {
  var carry = 0;
  for (var i = 0; i < m; i++) {
    carry += a[i] * factor + out[at + i];
    out[at + i] = carry;
    carry >>>= 32;
  }
  return carry;
}

/// Replaces [a] by `a * factor + addend` and returns the digit carried out.
int _scaleDigits(_Digits a, int m, int factor, int addend) {
  var carry = addend;
  for (var i = 0; i < m; i++) {
    carry += a[i] * factor;
    a[i] = carry;
    carry >>>= 32;
  }
  return carry;
}

/// Writes `a * b` to the zeroed `m + n` digits of [out].
void _multiplyDigits(_Digits out, _Digits a, int m, _Digits b, int n) {
  for (var j = 0; j < n; j++) {
    out[j + m] = _multiplyAdd(out, j, a, m, b[j]);
  }
}

/// Writes the square of [a] to the zeroed `2 * m` digits of [out]: each
/// product of two different digits once, all doubled, then the squares.
void _squareDigits(_Digits out, _Digits a, int m) {
  for (var j = 0; j < m; j++) {
    final factor = a[j];
    var carry = 0;
    for (var i = j + 1; i < m; i++) {
      carry += a[i] * factor + out[j + i];
      out[j + i] = carry;
      carry >>>= 32;
    }
    out[j + m] = carry;
  }
  var shifted = 0, carry = 0;
  for (var i = 0; i < m; i++) {
    final digit = a[i], square = digit * digit;
    final low = out[2 * i], high = out[2 * i + 1];
    carry += (low << 1 & _digitMask | shifted) + (square & _digitMask);
    out[2 * i] = carry;
    carry = (carry >>> 32) + (high << 1 & _digitMask | low >>> 31);
    carry += square >>> 32;
    out[2 * i + 1] = carry;
    carry >>>= 32;
    shifted = high >>> 31;
  }
}

/// Writes `a << 32 * digits + bits` to the `m + digits + 1` digits of [out],
/// whose low [digits] are zero. The storage may be that of [a].
void _shiftLeftDigits(_Digits out, _Digits a, int m, int digits, int bits) {
  var high = 0;
  for (var i = m - 1; i >= 0; i--) {
    final wide = a[i] << bits;
    out[i + digits + 1] = high | wide >>> 32;
    high = wide & _digitMask;
  }
  out[digits] = high;
}

/// Writes `a >> 32 * digits + bits` to the `m - digits` digits of [out], and
/// returns whether a bit that is not zero was dropped.
bool _shiftRightDigits(_Digits out, _Digits a, int m, int digits, int bits) {
  var dropped = 0;
  for (var i = 0; i < digits; i++) {
    dropped |= a[i];
  }
  var digit = a[digits];
  dropped |= digit & (1 << bits) - 1;
  for (var i = digits + 1; i < m; i++) {
    final next = a[i];
    out[i - digits - 1] = (next << 32 | digit) >>> bits;
    digit = next;
  }
  out[m - digits - 1] = digit >>> bits;
  return dropped != 0;
}

/// Divides [a] by [divisor] in place and returns the remainder.
int _divideByDigit(_Digits a, int m, int divisor) {
  var remainder = 0;
  for (var i = m - 1; i >= 0; i--) {
    final wide = remainder << 32 | a[i];
    // Half of an unsigned word is a signed word. Twice its quotient is the
    // quotient or one less.
    var quotient = (wide >>> 1) ~/ divisor << 1;
    remainder = wide - quotient * divisor;
    if (remainder >= divisor) {
      quotient++;
      remainder -= divisor;
    }
    a[i] = quotient;
  }
  return remainder;
}

/// Divides the `m + 1` digits of [a] by the [n] digits of [b], and leaves the
/// remainder in the low [n] digits of [a].
///
/// This is algorithm D of Knuth, The Art of Computer Programming, 4.3.1. The
/// highest bit of [b] is set, `n >= 2`, and the high [n] digits of [a] are
/// less than [b]. Writes the `m - n + 1` digits of the quotient if [quotient]
/// is given.
void _divideDigits(_Digits? quotient, _Digits a, int m, _Digits b, int n) {
  final high = b[n - 1], next = b[n - 2];
  for (var j = m - n; j >= 0; j--) {
    final top = a[j + n];
    int digit, rest;
    if (top == high) {
      digit = _digitMask;
      rest = a[j + n - 1] + high;
    } else {
      final wide = top << 32 | a[j + n - 1];
      digit = (wide >>> 1) ~/ high << 1;
      rest = wide - digit * high;
      if (rest >= high) {
        digit++;
        rest -= high;
      }
    }
    // Both sides are unsigned words, so compare them with the top bit turned.
    while (rest <= _digitMask &&
        digit * next ^ _signBit > (rest << 32 | a[j + n - 2]) ^ _signBit) {
      digit--;
      rest += high;
    }
    if (_subtractProduct(a, j, b, n, digit)) {
      digit--;
      _addBack(a, j, b, n);
    }
    if (quotient != null) quotient[j] = digit;
  }
}

/// Subtracts `b * factor` from the `n + 1` digits of [a] at [at], and returns
/// whether the difference is negative.
bool _subtractProduct(_Digits a, int at, _Digits b, int n, int factor) {
  var carry = 0;
  for (var i = 0; i < n; i++) {
    carry += b[i] * factor;
    final difference = a[at + i] - (carry & _digitMask);
    a[at + i] = difference;
    carry = (carry >>> 32) + (difference >>> 63);
  }
  final difference = a[at + n] - carry;
  a[at + n] = difference;
  return difference < 0;
}

void _addBack(_Digits a, int at, _Digits b, int n) {
  var carry = 0;
  for (var i = 0; i < n; i++) {
    carry += a[at + i] + b[i];
    a[at + i] = carry;
    carry >>>= 32;
  }
  a[at + n] = a[at + n] + carry;
}

/// Replaces the `2 * n + 1` digits of [a] by `a / 2^32n` modulo [modulus],
/// from digit [n] on, by the reduction of Montgomery. [inverse] is the digit
/// for which `modulus * inverse` is -1 modulo 2^32.
void _reduceDigits(_Digits a, _Digits modulus, int n, int inverse) {
  var carried = 0;
  for (var i = 0; i < n; i++) {
    final factor = a[i] * inverse & _digitMask;
    carried += a[i + n] + _multiplyAdd(a, i, modulus, n, factor);
    a[i + n] = carried;
    carried >>>= 32;
  }
  a[2 * n] = carried;
}

/// `base^exponent` modulo the odd [modulus], where [base] is less than it and
/// [exponent] is not zero.
///
/// Every factor is a number times `2^32n`, so that a product needs no division
/// but one reduction.
_BigInt _oddPower(_BigInt base, _BigInt exponent, _BigInt modulus) {
  final n = modulus._used, digits = modulus._digits;
  // Each step doubles the number of low bits that are right, from three on.
  final low = digits[0];
  var inverse = low;
  for (var bits = 3; bits < 32; bits *= 2) {
    inverse *= 2 - low * inverse;
  }
  inverse = -inverse & _digitMask;
  final wide = _Digits(2 * n + 1), factor = _Digits(n), result = _Digits(n);
  final scaled = (base << 32 * n).remainder(modulus);
  factor.copy(0, scaled._digits, 0, scaled._used);
  result.copy(0, factor, 0, n);

  void multiplyBy(_Digits other) {
    wide.clear();
    _multiplyDigits(wide, result, n, other, n);
    _montgomeryReduce(result, wide, digits, n, inverse);
  }

  for (var bit = exponent.bitLength - 2; bit >= 0; bit--) {
    multiplyBy(result);
    if (exponent._bit(bit)) multiplyBy(factor);
  }
  wide.clear();
  wide.copy(0, result, 0, n);
  _montgomeryReduce(result, wide, digits, n, inverse);
  return _BigInt(false, n, result);
}

/// Writes the reduction of [wide] to [out], less than [modulus].
void _montgomeryReduce(
  _Digits out,
  _Digits wide,
  _Digits modulus,
  int n,
  int inverse,
) {
  _reduceDigits(wide, modulus, n, inverse);
  out.copy(0, wide, n, n);
  // The result is below twice the modulus.
  if (wide[2 * n] != 0 || _compareDigits(out, n, modulus, n) >= 0) {
    _subtractDigits(out, out, n, modulus, n);
  }
}
