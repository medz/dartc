part of 'core.dart';

/// The digits of [radix] that an [int] from zero always holds, and the power
/// that they count up to.
(int, int) _radixChunk(int radix) {
  var count = 1, power = radix;
  while (power <= 0x7fffffffffffffff ~/ radix) {
    power *= radix;
    count++;
  }
  return (count, power);
}

String _bigIntText(_BigInt value, int radix) {
  if (value._used == 0) return '0';
  final bits = 64 * (value._used - 1) + _bitsOf(value._digits[value._used - 1]);
  return radix & radix - 1 == 0
      ? _bitGroupText(value, bits, radix.bitLength - 1)
      : _dividedText(value, bits, radix);
}

/// Text in base `2^width`, where each character is a group of bits.
String _bitGroupText(_BigInt value, int bits, int width) {
  final sign = value.isNegative ? 1 : 0;
  final length = (bits + width - 1) ~/ width + sign;
  final text = NarrowText(length);
  if (sign != 0) text[0] = 0x2d;
  final digits = value._digits, mask = (1 << width) - 1;
  for (var at = length - 1, bit = 0; at >= sign; at--, bit += width) {
    final i = bit >> 6, from = bit & 63;
    var group = digits[i] >>> from;
    if (from + width > 64 && i + 1 < value._used) {
      group |= digits[i + 1] << 64 - from;
    }
    text[at] = _digitCharacter(group & mask);
  }
  return text.finish();
}

String _dividedText(_BigInt value, int bits, int radix) {
  final (count, power) = _radixChunk(radix);
  var used = value._used;
  final digits = _Digits(used)..copy(0, value._digits, 0, used);
  // A chunk covers at least `power.bitLength - 1` bits.
  final chunks = _Digits(bits ~/ (power.bitLength - 1) + 1);
  var last = -1;
  while (used > 0) {
    chunks[++last] = _divideByDigit(digits, used, power);
    used = _usedDigits(digits, used);
  }
  var high = 0;
  for (var rest = chunks[last]; rest > 0; rest ~/= radix) {
    high++;
  }
  final sign = value.isNegative ? 1 : 0;
  final text = NarrowText(sign + high + last * count);
  if (sign != 0) text[0] = 0x2d;
  _writeChunk(text, sign, high, chunks[last], radix);
  for (var i = last - 1, at = sign + high; i >= 0; i--, at += count) {
    _writeChunk(text, at, count, chunks[i], radix);
  }
  return text.finish();
}

void _writeChunk(NarrowText text, int start, int count, int value, int radix) {
  for (var at = start + count - 1; at >= start; at--) {
    final quotient = radix == 10 ? value ~/ 10 : value ~/ radix;
    text[at] = _digitCharacter(value - quotient * radix);
    value = quotient;
  }
}

_BigInt? _parseBigInt(String source, int? radix) {
  final end = source.length;
  var at = 0;
  var negative = false;
  if (end > 0) {
    final first = source.codeUnitAt(0);
    negative = first == 0x2d;
    if (negative || first == 0x2b) at = 1;
  }
  if (radix == null && _startsHexadecimal(source, at, end)) {
    at += 2;
    radix = 16;
  }
  if (at == end) return null;
  return _parseMagnitude(source, at, end, radix ?? 10, negative);
}

/// Whether `0x` and a digit can fit from [at] to [end] and the prefix is there.
bool _startsHexadecimal(String source, int at, int end) =>
    at + 2 < end &&
    _unitAt(source, at) == 0x30 &&
    _unitAt(source, at + 1) | 0x20 == 0x78;

_BigInt? _parseMagnitude(
  String source,
  int at,
  int end,
  int radix,
  bool negative,
) {
  final (count, _) = _radixChunk(radix);
  final digits = _Digits(((end - at) * (radix - 1).bitLength >> 6) + 1);
  var used = 0;
  while (at < end) {
    final stop = end - at < count ? end : at + count;
    var value = 0, power = 1;
    for (; at < stop; at++) {
      final digit = _digitValue(source.codeUnitAt(at));
      if (digit >= radix) return null;
      value = value * radix + digit;
      power *= radix;
    }
    final carry = _scaleDigits(digits, used, power, value);
    if (carry != 0) digits[used++] = carry;
  }
  return _BigInt(negative, used, digits);
}
