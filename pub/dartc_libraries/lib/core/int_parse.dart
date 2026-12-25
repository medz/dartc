part of 'core.dart';

/// The int of [source], between spaces, or null if it is none or out of
/// range.
int? _parseInt(String source, int? radix) {
  // Up to 18 decimal digits and nothing else fit, whatever they are.
  final length = source.length;
  if (radix == null && length > 0 && length <= 18) {
    var value = 0, at = 0;
    for (; at < length; at++) {
      final digit = _unitAt(source, at) ^ 0x30;
      if (digit > 9) break;
      value = value * 10 + digit;
    }
    if (at == length) return value;
  }
  if (radix != null) RangeError.checkValueInInterval(radix, 2, 36, 'radix');
  final end = _endOfText(source);
  var at = _startOfText(source, end);
  if (at == end) return null;
  final first = source.codeUnitAt(at);
  final negative = first == 0x2d;
  if (negative || first == 0x2b) at++;
  if (at == end) return null;
  if (radix != null) return _parseDigits(source, at, end, radix, negative);
  if (_startsHexadecimal(source, at)) {
    return _parseWord(source, at + 2, end, negative);
  }
  return _parseDigits(source, at, end, 10, negative);
}

/// Reads down from zero, because the least int has no positive counterpart.
int? _parseDigits(String source, int at, int end, int radix, bool negative) {
  final limit = _signBit ~/ radix;
  var value = 0;
  for (; at < end; at++) {
    final digit = _digitValue(source.codeUnitAt(at));
    if (digit >= radix || value < limit) return null;
    value = value * radix - digit;
    if (value > 0) return null;
  }
  if (negative) return value;
  return value == _signBit ? null : -value;
}

/// Reads hexadecimal digits as an unsigned word.
int? _parseWord(String source, int at, int end, bool negative) {
  if (at == end) return null;
  var value = 0;
  for (; at < end; at++) {
    final digit = _digitValue(source.codeUnitAt(at));
    if (digit >= 16 || value >>> 60 != 0) return null;
    value = value << 4 | digit;
  }
  return negative ? -value : value;
}
