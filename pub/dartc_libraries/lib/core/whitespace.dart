part of 'core.dart';

/// Whether [unit] has the White_Space property of Unicode or is the byte
/// order mark.
bool _isWhitespace(int unit) => unit <= 0x20
    ? unit == 0x20 || unit >= 0x09 && unit <= 0x0d
    : unit >= 0x85 &&
          switch (unit) {
            0x85 || 0xa0 || 0x1680 || 0x2028 || 0x2029 => true,
            >= 0x2000 && <= 0x200a => true,
            0x202f || 0x205f || 0x3000 || 0xfeff => true,
            _ => false,
          };

/// The index after the last unit of [text] that is not a space, or zero.
int _endOfText(String text) {
  var end = text.length;
  while (end > 0 && _isWhitespace(text.codeUnitAt(end - 1))) {
    end--;
  }
  return end;
}

/// The index of the first unit of [text] before [end] that is not a space, or
/// [end].
int _startOfText(String text, int end) {
  var start = 0;
  while (start < end && _isWhitespace(text.codeUnitAt(start))) {
    start++;
  }
  return start;
}
