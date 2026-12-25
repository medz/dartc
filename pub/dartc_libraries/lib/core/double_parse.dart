part of 'core.dart';

/// The powers of ten that a double holds exactly.
const _exactPowers = <double>[
  1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, //
  1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22,
];

/// The double nearest to the number of [source], between spaces, or null if it
/// has none.
double? _parseDouble(String source) {
  final end = _endOfText(source);
  var at = _startOfText(source, end);
  if (at == end) return null;
  final first = source.codeUnitAt(at);
  final negative = first == 0x2d;
  if (negative || first == 0x2b) at++;
  final magnitude = _parseMagnitudeOfDouble(source, at, end);
  return magnitude == null || !negative ? magnitude : -magnitude;
}

double? _parseMagnitudeOfDouble(String source, int start, int end) {
  // The first 19 digits after the leading zeros fit in an unsigned word.
  var digits = 0, count = 0, exponent = 0;
  var at = start, mantissaDigits = 0;
  var truncated = false, pointAt = -1;
  for (; at < end; at++) {
    final unit = source.codeUnitAt(at), digit = unit ^ 0x30;
    if (digit < 10) {
      mantissaDigits++;
      if (count < 19) {
        digits = digits * 10 + digit;
        if (digits != 0) count++;
        if (pointAt >= 0) exponent--;
      } else {
        truncated |= digit != 0;
        if (pointAt < 0) exponent++;
      }
    } else if (unit == 0x2e && pointAt < 0) {
      pointAt = at;
    } else {
      break;
    }
  }
  if (mantissaDigits == 0) return _parseSpecial(source, start, end);
  final mantissaEnd = at;
  if (at < end) {
    final power = _parseExponent(source, at, end);
    if (power == null) return null;
    exponent += power;
  }
  if (digits == 0) return 0;
  if (!truncated) {
    if (digits >>> 53 == 0 && exponent >= -22 && exponent <= 22) {
      // Both operands are exact, so the operation rounds once.
      return exponent < 0
          ? digits / _exactPowers[-exponent]
          : digits * _exactPowers[exponent];
    }
    final near = _scaledToDouble(digits, exponent);
    if (near >= 0) return doubleFromBits(near);
  } else {
    // The number lies between the digits that were read and one more.
    final near = _scaledToDouble(digits, exponent);
    if (near >= 0 && near == _scaledToDouble(digits + 1, exponent)) {
      return doubleFromBits(near);
    }
  }
  return _parseExactly(source, start, mantissaEnd, exponent, count);
}

double? _parseSpecial(String source, int at, int end) {
  if (end - at == 3 && source.startsWith('NaN', at)) return double.nan;
  return end - at == 8 && source.startsWith('Infinity', at)
      ? double.infinity
      : null;
}

/// The exponent from the letter at [at] to [end]. One of more than nine digits
/// stands for any that is out of range.
int? _parseExponent(String source, int at, int end) {
  if (source.codeUnitAt(at) | 0x20 != 0x65 || ++at == end) return null;
  final first = source.codeUnitAt(at);
  final negative = first == 0x2d;
  if ((negative || first == 0x2b) && ++at == end) return null;
  var value = 0;
  for (; at < end; at++) {
    final digit = source.codeUnitAt(at) ^ 0x30;
    if (digit > 9) return null;
    if (value < 100000000000) value = value * 10 + digit;
  }
  return negative ? -value : value;
}

/// The encoding of the double nearest to `digits * 10^exponent`, where
/// [digits] is an unsigned word that is not zero, or -1 if 128 bits of the
/// power do not tell it.
int _scaledToDouble(int digits, int exponent) {
  // A word is below 10^20, and half of the least double above 10^-324.
  if (exponent < -342) return 0;
  if (exponent > 308) return _infinityBits;
  final zeros = leadingZeros(digits), scaled = digits << zeros;
  final (high, low) = _powerOfTen(exponent);
  final carry = _multiplyHigh(low, scaled);
  var second = high * scaled + carry;
  var first = _multiplyHigh(high, scaled) + _carryOf(second, carry);
  var binary = _binaryExponent(exponent) + 1 - zeros;
  if (first >= 0) {
    first = first << 1 | second >>> 63;
    second <<= 1;
    binary--;
  }
  // The power is rounded up, which can lift [second] by one, or by two after
  // the shift. That matters only where it is what lies above half way.
  if (second & -4 == 0) {
    final half = _halfOfDropped(binary);
    if (first & (half << 1) - 1 == half) return -1;
  }
  return _encodeRounded(first, second, binary);
}

const _infinityBits = 0x7ff0000000000000;

/// The value of the highest bit that a double drops from a word times
/// `2^binary`: the word has 64 bits and a double 53, or fewer near zero.
int _halfOfDropped(int binary) => switch (binary) {
  >= -1085 => 1 << 10,
  >= -1138 => 1 << -1075 - binary,
  _ => 0,
};

/// Encodes `first * 2^binary`, where the highest bit of [first] is set and
/// [second] tells whether more bits follow, as the nearest double, the even
/// one of two.
int _encodeRounded(int first, int second, int binary) {
  final biased = binary + 1086;
  if (biased > 2046) return _infinityBits;
  final half = _halfOfDropped(binary);
  if (half == 0) return 0;
  final dropped = biased < 1 ? 12 - biased : 11;
  final kept = dropped == 64 ? 0 : first >>> dropped;
  final up =
      first & half != 0 && (first & half - 1 | second != 0 || kept.isOdd);
  return kept + (biased < 1 ? 0 : biased - 1 << 52) + (up ? 1 : 0);
}

/// Divides the digits between [start] and [end], whose first [count] have the
/// decimal [exponent], as exact integers.
double _parseExactly(
  String source,
  int start,
  int end,
  int exponent,
  int count,
) {
  // Half way between two doubles there are at most 767 digits. A digit after
  // them stands for all that follow.
  final digits = NarrowText(769);
  var length = 0, rest = 0;
  for (var at = start; at < end; at++) {
    final digit = source.codeUnitAt(at) ^ 0x30;
    if (digit > 9 || length == 0 && digit == 0) continue;
    if (length < 768) {
      digits[length++] = digit + 0x30;
    } else {
      rest |= digit;
    }
  }
  final read = length;
  digits.fill(length, 769, 0x30);
  if (rest != 0) digits[length++] = 0x31;
  final power = exponent + count - (rest != 0 ? read + 1 : read);
  return _quotientOfPowers(
    _parseMagnitude(digits.finish(), 0, length, 10, false)!,
    power,
  );
}

double _quotientOfPowers(BigInt digits, int power) {
  final ten = BigInt.from(10);
  BigInt dividend = digits, divisor = BigInt.one;
  if (power >= 0) {
    dividend *= ten.pow(power);
  } else {
    divisor = ten.pow(-power);
  }
  // This shift gives a quotient of 64 or 65 bits.
  final shift = 64 - dividend.bitLength + divisor.bitLength;
  if (shift >= 0) {
    dividend <<= shift;
  } else {
    divisor <<= -shift;
  }
  final quotient = dividend ~/ divisor;
  final extra = quotient.bitLength - 64;
  final first = (quotient >> extra).toSigned(64).toInt();
  final exact = (quotient >> extra << extra) * divisor == dividend;
  return doubleFromBits(_encodeRounded(first, exact ? 0 : 1, extra - shift));
}
