part of 'core.dart';

/// Two decimal digits for each number below 100.
const _digitPairs =
    '00010203040506070809101112131415161718192021222324'
    '25262728293031323334353637383940414243444546474849'
    '50515253545556575859606162636465666768697071727374'
    '75767778798081828384858687888990919293949596979899';

/// The negative powers of ten from -10 on. The negative ints reach further
/// than the positive ones, so decimal text works on them.
const _negativePowers = <int>[
  -10,
  -100,
  -1000,
  -10000,
  -100000,
  -1000000,
  -10000000,
  -100000000,
  -1000000000,
  -10000000000,
  -100000000000,
  -1000000000000,
  -10000000000000,
  -100000000000000,
  -1000000000000000,
  -10000000000000000,
  -100000000000000000,
  -1000000000000000000,
];

/// The number of decimal digits of [value], which is not positive.
int _decimalLength(int value) {
  // 1233 / 4096 is just above log 2, so the guess is the length or one less.
  final guess = value.bitLength * 1233 >> 12;
  if (guess == 0) return 1;
  return value > _negativePowers[guess - 1] ? guess : guess + 1;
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

/// The number of characters of the decimal text of [value].
int _intTextLength(int value) =>
    value < 0 ? _decimalLength(value) + 1 : _decimalLength(-value);

/// Writes the decimal text of [value] before [end], where it has [length]
/// characters.
void _writeIntText(NarrowText text, int end, int length, int value) {
  if (value < 0) {
    text[end - length] = 0x2d;
    _writeDecimal(text, end, value);
  } else {
    _writeDecimal(text, end, -value);
  }
}

String _intText(int value) {
  final length = _intTextLength(value);
  final text = NarrowText(length);
  _writeIntText(text, length, length, value);
  return text.finish();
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
