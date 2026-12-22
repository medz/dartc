part of 'core.dart';

/// Two decimal digits for each number below 100.
const _digitPairs =
    '00010203040506070809101112131415161718192021222324'
    '25262728293031323334353637383940414243444546474849'
    '50515253545556575859606162636465666768697071727374'
    '75767778798081828384858687888990919293949596979899';

/// The number of decimal digits of [value], which is not positive. The negative
/// ints reach further than the positive ones, so decimal text works on them.
int _decimalLength(int value) {
  var length = 1;
  while (value <= -100000000) {
    value ~/= 100000000;
    length += 8;
  }
  if (value <= -10000) {
    value ~/= 10000;
    length += 4;
  }
  if (value <= -100) {
    value ~/= 100;
    length += 2;
  }
  return value <= -10 ? length + 1 : length;
}

/// Writes the digits of [value], which is not positive, before [end].
void _writeDecimal(NarrowText text, int end, int value) {
  while (value <= -100) {
    final rest = value ~/ 100;
    final pair = (rest * 100 - value) * 2;
    text[--end] = narrowUnitAt(_digitPairs, pair + 1);
    text[--end] = narrowUnitAt(_digitPairs, pair);
    value = rest;
  }
  if (value <= -10) {
    text[--end] = narrowUnitAt(_digitPairs, -2 * value + 1);
    text[--end] = narrowUnitAt(_digitPairs, -2 * value);
  } else {
    text[--end] = 0x30 - value;
  }
}

String _intText(int value) {
  final negative = value < 0 ? value : -value;
  final length = _decimalLength(negative) + (value < 0 ? 1 : 0);
  final text = NarrowText(length);
  if (value < 0) text[0] = 0x2d;
  _writeDecimal(text, length, negative);
  return text.finish();
}

/// The first number that has more than eight digits.
const _eightDigits = 100000000;

/// The eight decimal digits of [value], which is below [_eightDigits], one in
/// each byte from the first in the lowest one. Each step splits the numbers in
/// all lanes of the word at once. A product and a shift divide what is as small
/// as they are.
int _digitsOf(int value) {
  final high = value ~/ 10000, fours = high | (value - high * 10000) << 32;
  final hundreds = fours * 5243 >>> 19 & 0x0000007f0000007f;
  final twos = hundreds | (fours - hundreds * 100) << 16;
  final tens = twos * 103 >>> 10 & 0x000f000f000f000f;
  return tens | (twos - tens * 10) << 8;
}

String _intRadixText(int value, int radix) {
  RangeError.checkValueInInterval(radix, 2, 36, 'radix');
  if (radix == 10) return _intText(value);
  return radix & radix - 1 == 0
      ? _intBitGroupText(value, radix.bitLength - 1)
      : _intDividedText(value, radix);
}

String _intBitGroupText(int value, int width) {
  final sign = value < 0 ? 1 : 0;
  // As an unsigned word, the negation of the least int is its magnitude.
  var rest = value < 0 ? -value : value;
  final bits = 64 - leadingZeros(rest | 1);
  final length = (bits + width - 1) ~/ width + sign;
  final text = NarrowText(length), mask = (1 << width) - 1;
  for (var at = length - 1; at >= sign; at--) {
    text[at] = _digitCharacter(rest & mask);
    rest >>>= width;
  }
  if (sign != 0) text[0] = 0x2d;
  return text.finish();
}

String _intDividedText(int value, int radix) {
  final negative = value < 0 ? value : -value;
  var length = value < 0 ? 2 : 1;
  for (var rest = negative ~/ radix; rest != 0; rest ~/= radix) {
    length++;
  }
  final text = NarrowText(length);
  var rest = negative, at = length;
  do {
    final quotient = rest ~/ radix;
    text[--at] = _digitCharacter(quotient * radix - rest);
    rest = quotient;
  } while (rest != 0);
  if (value < 0) text[0] = 0x2d;
  return text.finish();
}

int _digitCharacter(int digit) => digit + (digit < 10 ? 0x30 : 0x57);

/// The value of a digit in base 36, or a number above 36.
int _digitValue(int unit) {
  final digit = unit ^ 0x30;
  if (digit < 10) return digit;
  final letter = (unit | 0x20) - 0x61;
  return letter >= 0 && letter < 26 ? letter + 10 : 0xff;
}
