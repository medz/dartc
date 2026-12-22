part of 'core.dart';

/// Text with a chosen number of digits. The exact value of the number is
/// rounded once, away from zero if it lies halfway.

String _doubleFixedText(double value, int fractionDigits) {
  RangeError.checkValueInInterval(fractionDigits, 0, 20, 'fractionDigits');
  if (!(value.abs() < 1e21)) return _doubleText(value);
  final digits = _roundedDecimal(value, fractionDigits);
  final sign = value.isNegative ? '-' : '';
  if (fractionDigits == 0) return '$sign$digits';
  final padded = digits.padLeft(fractionDigits + 1, '0');
  return '$sign${_withPoint(padded, padded.length - fractionDigits)}';
}

String _doubleExponentialText(double value, int? fractionDigits) {
  if (fractionDigits != null) {
    RangeError.checkValueInInterval(fractionDigits, 0, 20, 'fractionDigits');
  }
  final special = _specialText(value);
  if (special != null) return special;
  if (fractionDigits != null) {
    final (digits, exponent) = _roundedDigits(value, fractionDigits + 1);
    return _pointAndExponent(value, digits, exponent);
  }
  if (value == 0) return value.isNegative ? '-0e+0' : '0e+0';
  final (digits, exponent) = _shortestDigits(doubleBits(value));
  final length = _decimalLength(-digits);
  return _exponentialText(value < 0, digits, length, exponent + length - 1);
}

String _doublePrecisionText(double value, int precision) {
  RangeError.checkValueInInterval(precision, 1, 21, 'precision');
  final special = _specialText(value);
  if (special != null) return special;
  final (digits, exponent) = _roundedDigits(value, precision);
  if (exponent < -6 || exponent >= precision) {
    return _pointAndExponent(value, digits, exponent);
  }
  final sign = value.isNegative ? '-' : '';
  if (exponent < 0) return '${sign}0.${'0' * (-exponent - 1)}$digits';
  if (exponent == precision - 1) return '$sign$digits';
  return '$sign${_withPoint(digits, exponent + 1)}';
}

String _pointAndExponent(double value, String digits, int exponent) {
  final sign = value.isNegative ? '-' : '';
  final mantissa = digits.length == 1 ? digits : _withPoint(digits, 1);
  return '$sign${mantissa}e${exponent < 0 ? '' : '+'}$exponent';
}

String _withPoint(String digits, int whole) =>
    '${digits.substring(0, whole)}.${digits.substring(whole)}';

/// The first [count] digits of [value] and the exponent of the first one.
(String, int) _roundedDigits(double value, int count) {
  if (value == 0) return ('0' * count, 0);
  final (mantissa, exponent) = _decodeDouble(doubleBits(value));
  // The greatest power of ten below the highest bit. The number itself, or
  // the number that rounding makes of it, can have one more digit.
  final guess = (exponent + mantissa.bitLength - 1) * 78913 >> 18;
  final digits = _roundedDecimal(value, count - 1 - guess);
  return digits.length == count
      ? (digits, guess)
      : (_roundedDecimal(value, count - 2 - guess), guess + 1);
}

/// The digits of the integer nearest to the magnitude of `value * 10^power`.
String _roundedDecimal(double value, int power) {
  final (mantissa, exponent) = _decodeDouble(doubleBits(value));
  if (mantissa == 0) return '0';
  final shift = exponent + _binaryExponent(power) + 1;
  // The product below is less than 2^53, so this shift leaves less than half.
  if (shift < -54) return '0';
  if (shift > 10 || power > 324) {
    return _exactlyRounded(mantissa, exponent, power);
  }
  final (high, low) = _powerOfTen(power);
  final factor = shift < 0 ? mantissa : mantissa << shift;
  final carry = multiplyHigh(low, factor);
  final dropped = high * factor + carry;
  final whole = multiplyHigh(high, factor) + _carried(dropped, carry);
  final bits = shift < 0 ? -shift : 0;
  final half = bits == 0 ? dropped < 0 : whole >>> bits - 1 & 1 != 0;
  final rest = bits == 0
      ? dropped & ~_signBit
      : whole & (1 << bits - 1) - 1 | dropped;
  // A power that is rounded up can lift a number to half way.
  if (half && rest == 0 && (power < 0 || power > 55)) {
    return _exactlyRounded(mantissa, exponent, power);
  }
  return _intText((whole >>> bits) + (half ? 1 : 0));
}

String _exactlyRounded(int mantissa, int exponent, int power) {
  final ten = BigInt.from(10);
  var dividend = BigInt.from(mantissa), divisor = BigInt.one;
  if (exponent >= 0) {
    dividend <<= exponent;
  } else {
    divisor <<= -exponent;
  }
  if (power >= 0) {
    dividend *= ten.pow(power);
  } else {
    divisor *= ten.pow(-power);
  }
  return '${((dividend << 1) + divisor) ~/ (divisor << 1)}';
}
