part of 'core.dart';

/// An integer of any size, as a sign and a magnitude. The highest digit in use
/// is not zero, so zero uses none, and it is never negative.
abstract final class BigInt implements Comparable<BigInt> {
  static final BigInt zero = _BigInt.fromInt(0);
  static final BigInt one = _BigInt.fromInt(1);
  static final BigInt two = _BigInt.fromInt(2);

  /// Reads digits of [radix] after an optional sign. Without a radix the
  /// digits are decimal, or hexadecimal after `0x`.
  static BigInt parse(String source, {int? radix}) =>
      tryParse(source, radix: radix) ??
      (throw FormatException('Not an integer', source));

  static BigInt? tryParse(String source, {int? radix}) {
    if (radix != null) RangeError.checkValueInInterval(radix, 2, 36, 'radix');
    return _parseBigInt(source, radix);
  }

  /// The value of [value] without its fraction.
  factory BigInt.from(num value) => switch (value) {
    int() => _BigInt.fromInt(value),
    double() => _BigInt.fromDouble(value),
  };

  final bool isNegative;
  final int _used;
  final _Digits _digits;

  const BigInt._(this.isNegative, this._used, this._digits);

  BigInt _withSign(bool isNegative) =>
      _BigInt._(isNegative && _used != 0, _used, _digits);

  BigInt abs() => isNegative ? _withSign(false) : this;

  BigInt operator -() => _withSign(!isNegative);

  BigInt operator +(BigInt other) => _sum(other, other.isNegative);

  BigInt operator -(BigInt other) => _sum(other, !other.isNegative);

  /// Adds the magnitude of [other] with the sign [negative].
  BigInt _sum(BigInt other, bool negative) {
    final m = _used, n = other._used;
    if (isNegative == negative) {
      final out = _Digits((m > n ? m : n) + 1);
      if (m >= n) {
        _addDigits(out, _digits, m, other._digits, n);
      } else {
        _addDigits(out, other._digits, n, _digits, m);
      }
      return _BigInt(negative, out.length, out);
    }
    if (_compareDigits(_digits, m, other._digits, n) >= 0) {
      final out = _Digits(m);
      _subtractDigits(out, _digits, m, other._digits, n);
      return _BigInt(isNegative, m, out);
    }
    final out = _Digits(n);
    _subtractDigits(out, other._digits, n, _digits, m);
    return _BigInt(negative, n, out);
  }

  BigInt operator *(BigInt other) {
    final m = _used, n = other._used;
    final out = _Digits(m + n);
    if (identical(_digits, other._digits)) {
      _squareDigits(out, _digits, m);
    } else {
      _multiplyDigits(out, _digits, m, other._digits, n);
    }
    return _BigInt(isNegative != other.isNegative, m + n, out);
  }

  double operator /(BigInt other) => toDouble() / other.toDouble();

  /// The quotient without its fraction.
  BigInt operator ~/(BigInt other) => _divide(other).$1;

  /// The remainder of `~/`, with the sign of this integer.
  BigInt remainder(BigInt other) => _remainder(other);

  /// The remainder of the Euclidean division, never negative.
  BigInt operator %(BigInt other) {
    final rest = _remainder(other);
    return rest.isNegative ? rest._sum(other, false) : rest;
  }

  (BigInt, BigInt) _divide(BigInt divisor) {
    final m = _used, n = divisor._used;
    if (n == 0) throw UnsupportedError('Division by zero');
    if (m < n) return (_BigInt.fromInt(0), this);
    final negative = isNegative != divisor.isNegative;
    if (n == 1) {
      final quotient = _Digits(m)..copy(0, _digits, 0, m);
      final rest = _divideByDigit(quotient, m, divisor._digits[0]);
      return (
        _BigInt(negative, m, quotient),
        _BigInt.fromBits(isNegative, rest),
      );
    }
    final quotient = _Digits(m - n + 1);
    final rest = _divideInto(quotient, divisor);
    return (_BigInt(negative, m - n + 1, quotient), rest);
  }

  BigInt _remainder(BigInt divisor) {
    if (divisor._used < 2) return _divide(divisor).$2;
    return _used < divisor._used ? this : _divideInto(null, divisor);
  }

  /// Divides by [divisor], which has at least two digits and no more than this
  /// integer, and returns the remainder.
  BigInt _divideInto(_Digits? quotient, BigInt divisor) {
    final m = _used, n = divisor._used;
    final shift = 32 - divisor._digits[n - 1].bitLength;
    final scaled = _Digits(n + 1);
    _shiftLeftDigits(scaled, divisor._digits, n, 0, shift);
    final rest = _Digits(m + 1);
    _shiftLeftDigits(rest, _digits, m, 0, shift);
    _divideDigits(quotient, rest, m, scaled, n);
    _shiftRightDigits(rest, rest, n, 0, shift);
    return _BigInt(isNegative, n, rest);
  }

  BigInt operator <<(int shiftAmount) {
    RangeError.checkNotNegative(shiftAmount, 'shiftAmount');
    if (_used == 0) return this;
    final digits = shiftAmount >> 5;
    final out = _Digits(_used + digits + 1);
    _shiftLeftDigits(out, _digits, _used, digits, shiftAmount & 31);
    return _BigInt(isNegative, out.length, out);
  }

  BigInt operator >>(int shiftAmount) {
    RangeError.checkNotNegative(shiftAmount, 'shiftAmount');
    final digits = shiftAmount >> 5;
    if (digits >= _used) return _BigInt.fromInt(isNegative ? -1 : 0);
    // Rounding down a negative number can carry into one more digit.
    final length = _used - digits;
    final out = _Digits(length + 1);
    final dropped = _shiftRightDigits(
      out,
      _digits,
      _used,
      digits,
      shiftAmount & 31,
    );
    if (isNegative && dropped) _increment(out);
    return _BigInt(isNegative, length + 1, out);
  }

  /// Adds one to [digits], whose highest digit is zero.
  static void _increment(_Digits digits) {
    var i = 0;
    while (digits[i] == _digitMask) {
      digits[i++] = 0;
    }
    digits[i] = digits[i] + 1;
  }

  /// The complement of a negative number has the opposite of each of its bits
  /// and is not negative. The bit operators work on such magnitudes.
  BigInt operator ~() => _complementOf(this);

  static BigInt _complementOf(BigInt value) =>
      value._withSign(!value.isNegative)._sum(one, true);

  BigInt operator &(BigInt other) => switch ((isNegative, other.isNegative)) {
    (false, false) => _and(other),
    (true, true) => ~(~this)._or(~other),
    (false, true) => _andNot(~other),
    (true, false) => other._andNot(~this),
  };

  BigInt operator |(BigInt other) => switch ((isNegative, other.isNegative)) {
    (false, false) => _or(other),
    (true, true) => ~(~this)._and(~other),
    (false, true) => ~(~other)._andNot(this),
    (true, false) => ~(~this)._andNot(other),
  };

  BigInt operator ^(BigInt other) => switch ((isNegative, other.isNegative)) {
    (false, false) => _xor(other),
    (true, true) => (~this)._xor(~other),
    (false, true) => ~_xor(~other),
    (true, false) => ~(~this)._xor(other),
  };

  BigInt _and(BigInt other) {
    final n = _used < other._used ? _used : other._used;
    final a = _digits, b = other._digits, out = _Digits(n);
    for (var i = 0; i < n; i++) {
      out[i] = a[i] & b[i];
    }
    return _BigInt(false, n, out);
  }

  BigInt _andNot(BigInt other) {
    final m = _used, n = m < other._used ? m : other._used;
    final a = _digits, b = other._digits, out = _Digits(m);
    for (var i = 0; i < n; i++) {
      out[i] = a[i] & ~b[i];
    }
    out.copy(n, a, n, m - n);
    return _BigInt(false, m, out);
  }

  BigInt _or(BigInt other) {
    if (_used < other._used) return other._or(this);
    final m = _used, n = other._used;
    final a = _digits, b = other._digits, out = _Digits(m);
    for (var i = 0; i < n; i++) {
      out[i] = a[i] | b[i];
    }
    out.copy(n, a, n, m - n);
    return _BigInt(false, m, out);
  }

  BigInt _xor(BigInt other) {
    if (_used < other._used) return other._xor(this);
    final m = _used, n = other._used;
    final a = _digits, b = other._digits, out = _Digits(m);
    for (var i = 0; i < n; i++) {
      out[i] = a[i] ^ b[i];
    }
    out.copy(n, a, n, m - n);
    return _BigInt(false, m, out);
  }

  bool operator <(BigInt other) => compareTo(other) < 0;

  bool operator <=(BigInt other) => compareTo(other) <= 0;

  bool operator >(BigInt other) => compareTo(other) > 0;

  bool operator >=(BigInt other) => compareTo(other) >= 0;

  int compareTo(BigInt other) {
    if (isNegative != other.isNegative) return isNegative ? -1 : 1;
    final order = _compareDigits(_digits, _used, other._digits, other._used);
    return isNegative ? -order : order;
  }

  bool operator ==(Object other) =>
      other is BigInt &&
      isNegative == other.isNegative &&
      _compareDigits(_digits, _used, other._digits, other._used) == 0;

  int get hashCode {
    var hash = isNegative ? 1 : 0;
    for (var i = 0; i < _used; i++) {
      hash = (hash ^ _digits[i]) * 0x100000001b3;
      hash ^= hash >>> 29;
    }
    return hash & 0x3fffffff;
  }

  /// The number of bits that a two's complement integer needs beside its sign.
  int get bitLength {
    if (_used == 0) return 0;
    final length = 32 * (_used - 1) + _digits[_used - 1].bitLength;
    return isNegative && _isPowerOfTwo ? length - 1 : length;
  }

  bool get _isPowerOfTwo {
    final high = _digits[_used - 1];
    return high & high - 1 == 0 && _usedDigits(_digits, _used - 1) == 0;
  }

  int get sign => isNegative ? -1 : (_used == 0 ? 0 : 1);

  bool get isEven => _used == 0 || _digits[0].isEven;

  bool get isOdd => !isEven;

  BigInt pow(int exponent) {
    RangeError.checkNotNegative(exponent, 'exponent');
    if (exponent == 0) return one;
    var result = this;
    for (var bit = exponent.bitLength - 2; bit >= 0; bit--) {
      result *= result;
      if (exponent >> bit & 1 != 0) result *= this;
    }
    return result;
  }

  BigInt modPow(BigInt exponent, BigInt modulus) {
    if (exponent.isNegative) {
      throw ArgumentError.value(exponent, 'exponent', 'Is negative');
    }
    _checkModulus(modulus);
    final base = this % modulus;
    if (exponent._used == 0) return one % modulus;
    return modulus.isOdd
        ? _oddPower(base, exponent, modulus)
        : _power(base, exponent, modulus);
  }

  static void _checkModulus(BigInt modulus) {
    if (modulus.sign <= 0) {
      throw ArgumentError.value(modulus, 'modulus', 'Is not positive');
    }
  }

  static BigInt _power(BigInt base, BigInt exponent, BigInt modulus) {
    var result = base;
    for (var bit = exponent.bitLength - 2; bit >= 0; bit--) {
      result = (result * result)._remainder(modulus);
      if (exponent._bit(bit)) result = (result * base)._remainder(modulus);
    }
    return result;
  }

  bool _bit(int index) => _digits[index >> 5] >> (index & 31) & 1 != 0;

  BigInt modInverse(BigInt modulus) {
    _checkModulus(modulus);
    // Each remainder is the matching factor times this integer, modulo
    // [modulus].
    var previous = modulus, rest = this % modulus;
    var previousFactor = zero, factor = one;
    while (rest._used != 0) {
      final (quotient, next) = previous._divide(rest);
      previous = rest;
      rest = next;
      final product = quotient * factor;
      final nextFactor = previousFactor._sum(product, !product.isNegative);
      previousFactor = factor;
      factor = nextFactor;
    }
    if (previous != one) {
      throw ArgumentError.value(this, 'this', 'Has no inverse');
    }
    return previousFactor % modulus;
  }

  BigInt gcd(BigInt other) {
    var a = _withSign(false), b = other._withSign(false);
    while (b._used != 0) {
      if (a.isValidInt && b.isValidInt) {
        return _BigInt.fromInt(a.toInt().gcd(b.toInt()));
      }
      (a, b) = (b, a._remainder(b));
    }
    return a;
  }

  /// The low [width] bits as a number that is not negative.
  BigInt toUnsigned(int width) {
    RangeError.checkNotNegative(width, 'width');
    if (!isNegative && bitLength <= width) return this;
    final length = width + 31 >> 5;
    final out = _Digits(length);
    if (isNegative) {
      // Negate the magnitude, which is zero above its last digit.
      var borrow = 0;
      for (var i = 0; i < length; i++) {
        if (i < _used) borrow -= _digits[i];
        out[i] = borrow;
        borrow >>= 32;
      }
    } else {
      out.copy(0, _digits, 0, length);
    }
    if (width & 31 != 0) {
      out[length - 1] = out[length - 1] & (1 << (width & 31)) - 1;
    }
    return _BigInt(false, length, out);
  }

  /// The low [width] bits, the highest of which is the sign.
  BigInt toSigned(int width) {
    if (width < 1) throw RangeError.range(width, 1, null, 'width');
    if (bitLength < width) return this;
    final low = toUnsigned(width);
    if (low.bitLength < width) return low;
    return low - (one << width);
  }

  bool get isValidInt => _used < 2 || bitLength < 64;

  /// This integer, or the nearest [int].
  int toInt() {
    if (!isValidInt) {
      return isNegative ? -0x8000000000000000 : 0x7fffffffffffffff;
    }
    final magnitude = switch (_used) {
      0 => 0,
      1 => _digits[0],
      _ => _digits[1] << 32 | _digits[0],
    };
    return isNegative ? -magnitude : magnitude;
  }

  /// The nearest double, the even one of two.
  double toDouble() {
    final length = isNegative && _isPowerOfTwo ? bitLength + 1 : bitLength;
    if (length < 64) return toInt().toDouble();
    if (length > 1024) {
      return isNegative ? double.negativeInfinity : double.infinity;
    }
    // Keep 62 bits and one that tells whether a lower bit is set. Converting
    // them rounds once, and the power of two is exact.
    final shift = length - 62;
    final digits = shift >> 5, out = _Digits(_used - digits);
    final dropped = _shiftRightDigits(out, _digits, _used, digits, shift & 31);
    final high = out[1] << 32 | out[0];
    final scaled = (high << 1 | (dropped ? 1 : 0)).toDouble();
    final power = doubleFromBits(shift - 1 + 1023 << 52);
    return isNegative ? -scaled * power : scaled * power;
  }

  String toString() => _bigIntText(this, 10);

  String toRadixString(int radix) {
    RangeError.checkValueInInterval(radix, 2, 36, 'radix');
    return _bigIntText(this, radix);
  }
}

final class _BigInt extends BigInt {
  const _BigInt._(super.isNegative, super._used, super._digits) : super._();

  factory _BigInt(bool isNegative, int length, _Digits digits) {
    final used = _usedDigits(digits, length);
    return _BigInt._(isNegative && used != 0, used, digits);
  }

  factory _BigInt.fromInt(int value) =>
      // The negation of the least integer is its magnitude as unsigned bits.
      _BigInt.fromBits(value < 0, value < 0 ? -value : value);

  factory _BigInt.fromBits(bool isNegative, int magnitude) => _BigInt(
    isNegative,
    2,
    _Digits(2)
      ..[0] = magnitude
      ..[1] = magnitude >>> 32,
  );

  factory _BigInt.fromDouble(double value) {
    if (!value.isFinite) throw UnsupportedError('$value is not an integer');
    final bits = doubleBits(value);
    final exponent = (bits >>> 52 & 0x7ff) - 1075;
    if (exponent < -52) return _BigInt.fromInt(0);
    final mantissa = bits & 0xfffffffffffff | 0x10000000000000;
    if (exponent <= 0) {
      return _BigInt.fromBits(value < 0, mantissa >>> -exponent);
    }
    final digits = _Digits((exponent >> 5) + 3);
    final parts = _BigInt.fromBits(false, mantissa);
    _shiftLeftDigits(digits, parts._digits, 2, exponent >> 5, exponent & 31);
    return _BigInt(value < 0, digits.length, digits);
  }
}
