part of 'core.dart';

const _fractionMask = 0xfffffffffffff;
const _hiddenBit = 0x10000000000000;

/// The integers with `mantissa * 2^exponent` equal to the finite number that
/// [bits] encode, apart from its sign.
(int, int) _decodeDouble(int bits) {
  final biased = bits >>> 52 & 0x7ff, fraction = bits & _fractionMask;
  return biased == 0
      ? (fraction, -1074)
      : (fraction | _hiddenBit, biased - 1075);
}

/// The fewest decimal digits, as `digits * 10^exponent`, that lie nearer to a
/// positive finite number than to any other, and among those the nearest.
///
/// This is Schubfach, by Raffaello Giulietti: the interval that rounds to the
/// number is wider than one power of ten and no wider than ten of them, so
/// four candidates suffice.
(int, int) _shortestDigits(double value) {
  final (mantissa, exponent) = _decodeDouble(doubleBits(value));
  if (exponent <= 0 && trailingZeros(mantissa) >= -exponent) {
    // An integer below 2^53 has no shorter text than its own digits.
    return _withoutZeros(mantissa >>> -exponent, 0);
  }
  // No two decimals of at most 15 digits are nearest to the same number, so
  // thousandths that are nearest to this one have no shorter text.
  final scaled = value * 1000, thousandths = truncated(scaled);
  if (scaled < 1e15 && thousandths / 1000 == value) {
    return _withoutZeros(thousandths, -3);
  }
  // Below a power of two the numbers are twice as dense.
  final narrow = mantissa == _hiddenBit && exponent > -1074;
  final scale = exponent * 1262611 - (narrow ? 524031 : 0) >> 22;
  final shift = exponent + _binaryExponent(-scale) + 1;
  final (high, low) = _powerOfTen(-scale);
  final fourfold = _roundToOdd(high, low, mantissa << 2 << shift);
  // An odd mantissa does not own the ends of its interval.
  final odd = mantissa & 1;
  final from =
      _roundToOdd(high, low, (mantissa << 2) - (narrow ? 1 : 2) << shift) + odd;
  final to = _roundToOdd(high, low, (mantissa << 2) + 2 << shift) - odd;
  final digits = fourfold >> 2;
  if (digits >= 10) {
    final tens = digits ~/ 10, below = tens * 40;
    final hasBelow = from <= below, hasAbove = below + 40 <= to;
    if (hasBelow != hasAbove) {
      return _withoutZeros(hasAbove ? tens + 1 : tens, scale + 1);
    }
  }
  final below = digits << 2;
  final hasBelow = from <= below, hasAbove = below + 4 <= to;
  final middle = below + 2;
  final up = hasBelow != hasAbove
      ? hasAbove
      : fourfold > middle || fourfold == middle && digits.isOdd;
  return _withoutZeros(up ? digits + 1 : digits, scale);
}

/// The product divided by 2^128, with its lowest bit set if anything was
/// dropped.
int _roundToOdd(int high, int low, int factor) {
  final carry = _multiplyHigh(low, factor);
  final dropped = high * factor + carry;
  final result = _multiplyHigh(high, factor) + _carryOf(dropped, carry);
  // The power is up to one too large, which can add one to what is dropped.
  return dropped & -2 != 0 ? result | 1 : result;
}

/// Moves the zeros at the end of [digits], which is not zero, to [exponent].
(int, int) _withoutZeros(int digits, int exponent) {
  if (digits % 10 != 0) return (digits, exponent);
  // A short text has many zeros, of which this step takes most.
  final eight = digits ~/ 100000000;
  if (eight * 100000000 == digits) {
    digits = eight;
    exponent += 8;
  }
  while (true) {
    final rest = digits ~/ 10;
    if (rest * 10 != digits) return (digits, exponent);
    digits = rest;
    exponent++;
  }
}

String _doubleText(double value) {
  final special = _specialText(value);
  if (special != null) return special;
  if (value == 0) return doubleBits(value) < 0 ? '-0.0' : '0.0';
  final (digits, exponent) = _shortestDigits(value.abs());
  final length = _decimalLength(-digits);
  final leading = exponent + length - 1;
  return leading < -6 || leading > 20
      ? _exponentialText(value < 0, digits, length, leading)
      : _positionalText(value < 0, digits, length, exponent);
}

/// The text of a value that is not a finite number.
String? _specialText(double value) {
  if (value.isFinite) return null;
  if (value.isNaN) return 'NaN';
  return value < 0 ? '-Infinity' : 'Infinity';
}

/// Text with a decimal point and at least one digit on each side of it.
String _positionalText(bool negative, int digits, int length, int exponent) {
  final sign = negative ? 1 : 0;
  final whole = length + exponent;
  final NarrowText text;
  if (exponent >= 0) {
    // Digits, zeros and `.0`.
    text = NarrowText(sign + whole + 2);
    _writeDecimal(text, sign + length, -digits);
    text.fill(sign + length, sign + whole, 0x30);
    text[sign + whole] = 0x2e;
    text[sign + whole + 1] = 0x30;
  } else if (whole > 0) {
    // Write the digits one place too far, then move the whole part back.
    text = NarrowText(sign + length + 1);
    _writeDecimal(text, sign + length + 1, -digits);
    text.copy(sign, text, sign + 1, whole);
    text[sign + whole] = 0x2e;
  } else {
    // `0.`, zeros and digits.
    text = NarrowText(sign + 2 - exponent);
    text.fill(sign, sign + 2 - whole, 0x30);
    text[sign + 1] = 0x2e;
    _writeDecimal(text, sign + 2 - exponent, -digits);
  }
  if (negative) text[0] = 0x2d;
  return text.finish();
}

/// `d.ddde+x`, where [digits] has [length] digits.
String _exponentialText(bool negative, int digits, int length, int exponent) {
  final sign = negative ? 1 : 0, point = length > 1 ? 1 : 0;
  final magnitude = exponent < 0 ? exponent : -exponent;
  final mantissaEnd = sign + length + point;
  final end = mantissaEnd + 2 + _decimalLength(magnitude);
  final text = NarrowText(end);
  _writeDecimal(text, mantissaEnd, -digits);
  if (point != 0) {
    text[sign] = text[sign + 1];
    text[sign + 1] = 0x2e;
  }
  text[mantissaEnd] = 0x65;
  text[mantissaEnd + 1] = exponent < 0 ? 0x2d : 0x2b;
  _writeDecimal(text, end, magnitude);
  if (negative) text[0] = 0x2d;
  return text.finish();
}
