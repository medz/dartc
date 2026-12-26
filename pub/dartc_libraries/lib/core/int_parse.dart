part of 'core.dart';

/// The int of [source], between spaces, or null if it is none or out of
/// range.
int? _parseInt(String source, int? radix) {
  // One to 18 decimal digits fit in an int. Check the width once.
  final length = textBytes(source);
  if ((radix ?? 10) == 10 && isIndex(length - 1, 18) && isNarrow(source)) {
    var value = 0, at = 0;
    while (true) {
      final digit = narrowUnitAt(source, at) ^ 0x30;
      if (digit > 9) break;
      value = value * 10 + digit;
      if (++at == length) return value;
    }
  }
  if (radix != null) RangeError.checkValueInInterval(radix, 2, 36, 'radix');
  final end = _endOfText(source);
  var at = _startOfText(source, end);
  if (at == end) return null;
  final first = _unitAt(source, at);
  final negative = first == 0x2d;
  if (negative || first == 0x2b) at++;
  if (at == end) return null;
  if (radix == null && _startsHexadecimal(source, at, end)) {
    return _parseWord(source, at + 2, end, negative);
  }
  return _parseDigits(source, at, end, radix ?? 10, negative);
}

/// Reads down from zero, because the least int has no positive counterpart.
int? _parseDigits(String source, int at, int end, int radix, bool negative) {
  final limit = _signBit ~/ radix;
  var value = 0;
  for (; at < end; at++) {
    final digit = _digitValue(_unitAt(source, at));
    if (digit >= radix || value < limit) return null;
    value = value * radix - digit;
    if (value > 0) return null;
  }
  if (negative) return value;
  return value == _signBit ? null : -value;
}

/// Reads hexadecimal digits as an unsigned word.
int? _parseWord(String source, int at, int end, bool negative) {
  var value = 0;
  for (; at < end; at++) {
    final digit = _digitValue(_unitAt(source, at));
    if (digit >= 16 || value >>> 60 != 0) return null;
    value = value << 4 | digit;
  }
  return negative ? -value : value;
}
