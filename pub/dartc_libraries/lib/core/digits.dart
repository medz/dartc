part of 'core.dart';

/// Storage for digits in base 2^64, which are words without signs.
extension type _Digits._(Bytes _bytes) {
  _Digits(int length) : _bytes = Bytes(8 * length);

  int get length => _bytes.length >> 3;
  int operator [](int index) => _bytes.getInt64(8 * index);
  void operator []=(int index, int digit) => _bytes.set64(8 * index, digit);

  void copy(int at, _Digits source, int start, int count) =>
      _bytes.copy(8 * at, source._bytes, 8 * start, 8 * count);

  void clear() => _bytes.fill(0, _bytes.length, 0);
}

/// Little-endian magnitudes in base 2^64. A magnitude is its storage and the
/// number of digits in use, so a kernel never allocates and an operand never
/// needs a zero above its last digit.

/// The number of digits below which the highest digit is not zero.
int _usedDigits(_Digits a, int length) {
  while (length > 0 && a[length - 1] == 0) {
    length--;
  }
  return length;
}

/// The number of bits below which the highest one of [digit] is a one.
int _bitsOf(int digit) => 64 - leadingZeros(digit);

/// Whether [a] is less than [b] as a word without a sign.
bool _isLess(int a, int b) => carryOf(a, b) != 0;

int _compareDigits(_Digits a, int m, _Digits b, int n) {
  if (m != n) return m < n ? -1 : 1;
  for (var i = m - 1; i >= 0; i--) {
    final x = a[i], y = b[i];
    if (x != y) return _isLess(x, y) ? -1 : 1;
  }
  return 0;
}

/// Writes `a + b` to the `m + 1` digits of [out], where `m >= n`.
void _addDigits(_Digits out, _Digits a, int m, _Digits b, int n) {
  var carry = 0;
  for (var i = 0; i < n; i++) {
    final x = a[i], part = x + b[i];
    final over = carryOf(part, x);
    final sum = part + carry;
    carry = over + carryOf(sum, carry);
    out[i] = sum;
  }
  for (var i = n; i < m; i++) {
    final sum = a[i] + carry;
    carry = carryOf(sum, carry);
    out[i] = sum;
  }
  out[m] = carry;
}

/// Writes `a - b` to the `m` digits of [out], where `a >= b`.
void _subtractDigits(_Digits out, _Digits a, int m, _Digits b, int n) {
  // The sum with the complement of [b] and one, which carries where the
  // difference does not borrow.
  var carry = 1;
  for (var i = 0; i < n; i++) {
    final x = a[i], part = x + ~b[i];
    final over = carryOf(part, x);
    final sum = part + carry;
    carry = over + carryOf(sum, carry);
    out[i] = sum;
  }
  var borrow = 1 - carry;
  for (var i = n; i < m; i++) {
    final x = a[i];
    out[i] = x - borrow;
    borrow = carryOf(x, borrow);
  }
}

/// Adds the [m] digits of [a] times [factor] to [out] from digit [at], and
/// returns the digit carried out.
///
/// The largest sum is (2^64 - 1)^2 + 2 * (2^64 - 1) = 2^128 - 1.
int _multiplyAdd(_Digits out, int at, _Digits a, int m, int factor) {
  var carry = 0;
  for (var i = 0; i < m; i++, at++) {
    final digit = a[i], own = out[at];
    // The carry comes last, as it waits for the digit before.
    final part = digit * factor + own;
    final high = multiplyHigh(digit, factor) + carryOf(part, own);
    final low = part + carry;
    carry = high + carryOf(low, carry);
    out[at] = low;
  }
  return carry;
}

/// Replaces [a] by `a * factor + addend` and returns the digit carried out.
int _scaleDigits(_Digits a, int m, int factor, int addend) {
  var carry = addend;
  for (var i = 0; i < m; i++) {
    final digit = a[i], low = digit * factor + carry;
    carry = multiplyHigh(digit, factor) + carryOf(low, carry);
    a[i] = low;
  }
  return carry;
}

/// Writes `a * b` to [out], which is zero.
void _multiplyDigits(_Digits out, _Digits a, int m, _Digits b, int n) {
  for (var j = 0; j < n; j++) {
    out[j + m] = _multiplyAdd(out, j, a, m, b[j]);
  }
}

/// Writes the square of [a] to [out], which is zero: each product of two
/// different digits once, all doubled, then the squares.
void _squareDigits(_Digits out, _Digits a, int m) {
  for (var j = 0; j < m; j++) {
    final factor = a[j];
    var carry = 0;
    for (var i = j + 1; i < m; i++) {
      final digit = a[i], own = out[j + i];
      final part = digit * factor + own;
      final high = multiplyHigh(digit, factor) + carryOf(part, own);
      final low = part + carry;
      carry = high + carryOf(low, carry);
      out[j + i] = low;
    }
    out[j + m] = carry;
  }
  var shifted = 0, carry = 0;
  for (var i = 0; i < m; i++) {
    final digit = a[i], square = digit * digit;
    final low = out[2 * i], high = out[2 * i + 1];
    final doubled = low << 1 | shifted;
    var sum = doubled + square;
    var above = carryOf(sum, square);
    sum += carry;
    above += carryOf(sum, carry);
    out[2 * i] = sum;
    final upper = high << 1 | low >>> 63;
    sum = upper + multiplyHigh(digit, digit);
    carry = carryOf(sum, upper);
    sum += above;
    carry += carryOf(sum, above);
    out[2 * i + 1] = sum;
    shifted = high >>> 63;
  }
}

/// Writes `a << 64 * digits + bits` to the `m + digits + 1` digits of [out],
/// whose low [digits] are zero. The storage may be that of [a].
void _shiftLeftDigits(_Digits out, _Digits a, int m, int digits, int bits) {
  var high = 0;
  if (bits == 0) {
    out.copy(digits, a, 0, m);
    out[m + digits] = 0;
    return;
  }
  final others = 64 - bits;
  for (var i = m - 1; i >= 0; i--) {
    final digit = a[i];
    out[i + digits + 1] = high | digit >>> (others & 63);
    high = digit << (bits & 63);
  }
  out[digits] = high;
}

/// Writes `a >> 64 * digits + bits` to the `m - digits` digits of [out], and
/// returns whether a bit that is not zero was dropped.
bool _shiftRightDigits(_Digits out, _Digits a, int m, int digits, int bits) {
  var dropped = 0;
  for (var i = 0; i < digits; i++) {
    dropped |= a[i];
  }
  if (bits == 0) {
    out.copy(0, a, digits, m - digits);
    return dropped != 0;
  }
  var digit = a[digits];
  final others = 64 - bits;
  dropped |= digit << (others & 63);
  for (var i = digits + 1; i < m; i++) {
    final next = a[i];
    out[i - digits - 1] = digit >>> (bits & 63) | next << (others & 63);
    digit = next;
  }
  out[m - digits - 1] = digit >>> (bits & 63);
  return dropped != 0;
}

/// What a division by [divisor], whose highest bit is set, multiplies by:
/// (2^128 - 1) ~/ divisor - 2^64. See Möller and Granlund, Improved division by
/// invariant integers, https://gmplib.org/~tege/division-paper.pdf.
int _inverseOf(int divisor) {
  const half = 0xffffffff;
  final high = divisor >>> 32, low = divisor & half;
  // Two digits in base 2^32 of what [top] and [next] give, as a word divided by
  // a half and corrected by the other half.
  var rest = ~divisor, result = 0;
  for (var i = 0; i < 2; i++) {
    var digit = (rest >>> 1) ~/ high << 1;
    var left = rest - digit * high;
    if (left >= high) {
      digit++;
      left -= high;
    }
    while (digit > half || _isLess(left << 32 | half, digit * low)) {
      digit--;
      left += high;
      if (left > half) break;
    }
    rest = (rest << 32 | half) - digit * divisor;
    result = result << 32 | digit;
  }
  return result;
}

/// Divides [high] and [low] by [divisor], whose highest bit is set and which is
/// above [high], with its [inverse].
@pragma('vm:prefer-inline')
(int quotient, int remainder) _divideTwo(
  int high,
  int low,
  int divisor,
  int inverse,
) {
  final part = inverse * high + low;
  var quotient = multiplyHigh(inverse, high) + high + carryOf(part, low) + 1;
  var rest = low - quotient * divisor;
  if (_isLess(part, rest)) {
    quotient--;
    rest += divisor;
  }
  if (!_isLess(rest, divisor)) {
    quotient++;
    rest -= divisor;
  }
  return (quotient, rest);
}

/// Divides [a] by [divisor] in place and returns the remainder.
int _divideByDigit(_Digits a, int m, int divisor) {
  final shift = leadingZeros(divisor), scaled = divisor << shift;
  final inverse = _inverseOf(scaled);
  // The digits are divided as if they were moved to the left as well.
  var next = a[m - 1], rest = next >>> 1 >>> (~shift & 63);
  for (var i = m - 1; i >= 0; i--) {
    final digit = next;
    next = i > 0 ? a[i - 1] : 0;
    final low = digit << (shift & 63) | next >>> 1 >>> (~shift & 63);
    int quotient;
    (quotient, rest) = _divideTwo(rest, low, scaled, inverse);
    a[i] = quotient;
  }
  return rest >>> shift;
}

/// Divides the `m + 1` digits of [a] by the [n] digits of [b], and leaves the
/// remainder in the low [n] digits of [a].
///
/// This is algorithm D of Knuth, The Art of Computer Programming, 4.3.1. The
/// highest bit of [b] is set, `n >= 2`, and the high [n] digits of [a] are
/// less than [b]. Writes the `m - n + 1` digits of the quotient if [quotient]
/// is given.
void _divideDigits(_Digits? quotient, _Digits a, int m, _Digits b, int n) {
  final high = b[n - 1], next = b[n - 2], inverse = _inverseOf(high);
  for (var j = m - n; j >= 0; j--) {
    final top = a[j + n], second = a[j + n - 1], third = a[j + n - 2];
    int digit, rest;
    var isOver = false;
    if (top == high) {
      digit = -1;
      rest = second + high;
      isOver = _isLess(rest, high);
    } else {
      (digit, rest) = _divideTwo(top, second, high, inverse);
    }
    // At most twice, the next digit shows that the quotient is too large.
    while (!isOver) {
      final above = multiplyHigh(digit, next);
      if (_isLess(above, rest) ||
          above == rest && !_isLess(third, digit * next)) {
        break;
      }
      digit--;
      rest += high;
      isOver = _isLess(rest, high);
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
  for (var i = 0; i < n; i++, at++) {
    final digit = b[i], own = a[at], low = digit * factor + carry;
    carry = multiplyHigh(digit, factor) + carryOf(low, carry);
    carry += carryOf(own, low);
    a[at] = own - low;
  }
  final own = a[at];
  a[at] = own - carry;
  return _isLess(own, carry);
}

void _addBack(_Digits a, int at, _Digits b, int n) {
  var carry = 0;
  for (var i = 0; i < n; i++, at++) {
    final x = b[i], part = x + a[at];
    final over = carryOf(part, x);
    final sum = part + carry;
    carry = over + carryOf(sum, carry);
    a[at] = sum;
  }
  a[at] = a[at] + carry;
}

/// Replaces the `2 * n + 1` digits of [a] by `a / 2^64n` modulo [modulus], from
/// digit [n] on, by the reduction of Montgomery. [inverse] is the digit for
/// which `modulus * inverse` is -1 modulo 2^64.
void _reduceDigits(_Digits a, _Digits modulus, int n, int inverse) {
  var carried = 0;
  for (var i = 0; i < n; i++) {
    final factor = a[i] * inverse;
    var sum = _multiplyAdd(a, i, modulus, n, factor) + carried;
    carried = carryOf(sum, carried);
    final own = a[i + n];
    sum += own;
    carried += carryOf(sum, own);
    a[i + n] = sum;
  }
  a[2 * n] = carried;
}

/// `base^exponent` modulo the odd [modulus], where [base] is less than it and
/// [exponent] is not zero.
///
/// Every factor is a number times `2^64n`, so that a product needs no division
/// but one reduction. A long exponent takes up to five of its bits at once.
_BigInt _oddPower(_BigInt base, _BigInt exponent, _BigInt modulus) {
  final n = modulus._used, digits = modulus._digits;
  // Each step doubles the number of low bits that are right, from three on.
  final low = digits[0];
  var inverse = low;
  for (var bits = 3; bits < 64; bits *= 2) {
    inverse *= 2 - low * inverse;
  }
  inverse = -inverse;
  final wide = _Digits(2 * n + 1), result = _Digits(n);
  void multiply(_Digits out, _Digits factor) {
    wide.clear();
    _multiplyDigits(wide, out, n, factor, n);
    _montgomeryReduce(out, wide, digits, n, inverse);
  }

  void square() {
    wide.clear();
    _squareDigits(wide, result, n);
    _montgomeryReduce(result, wide, digits, n, inverse);
  }

  final scaled = (base << 64 * n).remainder(modulus);
  result.copy(0, scaled._digits, 0, scaled._used);
  // The odd powers of the base, up to the one of five bits.
  final top = exponent.bitLength - 1, isLong = top > 48;
  final powers = _Digits(isLong ? 16 * n : n), power = _Digits(n);
  powers.copy(0, result, 0, n);
  if (isLong) {
    power.copy(0, result, 0, n);
    square();
    for (var i = 1; i < 16; i++) {
      multiply(power, result);
      powers.copy(i * n, power, 0, n);
    }
  }
  var bit = top;
  while (bit >= 0) {
    if (!exponent._bit(bit)) {
      square();
      bit--;
      continue;
    }
    // As many bits as a power has, of which the last is one.
    var last = !isLong
        ? bit
        : bit > 4
        ? bit - 4
        : 0;
    while (!exponent._bit(last)) {
      last++;
    }
    final isFirst = bit == top;
    var odd = 0;
    for (; bit >= last; bit--) {
      odd = 2 * odd + (exponent._bit(bit) ? 1 : 0);
      if (!isFirst) square();
    }
    power.copy(0, powers, (odd >> 1) * n, n);
    isFirst ? result.copy(0, power, 0, n) : multiply(result, power);
  }
  wide
    ..clear()
    ..copy(0, result, 0, n);
  _montgomeryReduce(result, wide, digits, n, inverse);
  return _BigInt(false, n, result);
}

/// Writes the reduction of [wide] to the [n] digits of [out], less than
/// [modulus].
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
