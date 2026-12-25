import 'dart:typed_data';

/// Reads the numbers that literals stand for.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9230-L9330)
final class NumberReader(final Uint8List _source) {
  /// The literal at [start] without the `_` between its digits.
  String _text(int start) {
    final text = StringBuffer();
    final isHexadecimal =
        start + 1 < _source.length &&
        _source[start] == 0x30 &&
        _source[start + 1] | 0x20 == 0x78;
    for (var at = start; at < _source.length; at++) {
      final unit = _source[at], lower = unit | 0x20;
      final isDigit = unit >= 0x30 && unit <= 0x39;
      final isInside = switch (unit) {
        0x5f => true,
        _ when isDigit => true,
        // The digits of a hexadecimal number have no sign or period.
        _ when isHexadecimal =>
          at == start + 1 || lower >= 0x61 && lower <= 0x66,
        0x2e =>
          at + 1 < _source.length &&
              _source[at + 1] >= 0x30 &&
              _source[at + 1] <= 0x39,
        0x2b || 0x2d => at > start && _source[at - 1] | 0x20 == 0x65,
        _ => lower == 0x65,
      };
      if (!isInside) break;
      if (unit != 0x5f) text.writeCharCode(unit);
    }
    return text.toString();
  }

  /// The value of the integer at [start], behind a minus if it [isNegated], or
  /// null if no `int` has it.
  int? integer(int start, {bool isNegated = false}) {
    final text = _text(start), value = _whole(text);
    if (text.startsWith(_hexadecimal)) {
      if (value.bitLength > 64) return null;
      final signed = value.toSigned(64).toInt();
      return isNegated ? -signed : signed;
    }
    final signed = isNegated ? -value : value;
    return signed.isValidInt ? signed.toInt() : null;
  }

  /// The value of the integer at [start] as a `double`, or null if none has it
  /// precisely.
  double? whole(int start) {
    final value = _whole(_text(start)), result = value.toDouble();
    return result.isFinite && BigInt.from(result) == value ? result : null;
  }

  double floating(int start) => double.parse(_text(start));

  static const tooLarge = 'This number needs more than 64 bits.';
  static const tooPrecise = "No 'double' has exactly this value.";

  static final _hexadecimal = RegExp('0[xX]');

  static BigInt _whole(String text) => text.startsWith(_hexadecimal)
      ? BigInt.parse(text.substring(2), radix: 16)
      : BigInt.parse(text);
}
