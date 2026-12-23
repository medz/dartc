/// The decimal digits of small numbers, for text that is written in words.
library;

import 'package:dartc_libraries/primitives.dart';

/// The first number that has more than eight digits.
const eightDigits = 100000000;

/// The eight decimal digits of [value], which is below [eightDigits], one in
/// each byte from the first in the lowest one. Each step splits the numbers in
/// all lanes of the word at once. A product and a shift divide what is as small
/// as they are.
int digitsOf(int value) {
  final high = value ~/ 10000, fours = high | (value - high * 10000) << 32;
  final hundreds = fours * 5243 >>> 19 & 0x0000007f0000007f;
  final twos = hundreds | (fours - hundreds * 100) << 16;
  final tens = twos * 103 >>> 10 & 0x000f000f000f000f;
  return tens | (twos - tens * 10) << 8;
}

/// The bits that the zeros before the first of these [digits] take. A zero has
/// one digit too.
int zeroBits(int digits) => trailingZeros(digits | 1 << 56) & 56;
