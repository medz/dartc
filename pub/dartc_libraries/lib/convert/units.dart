part of 'convert.dart';

/// A word whose bytes are each one, and one whose bytes are each 0x80.
const _ones = 0x0101010101010101;
const _tops = 0x80 * _ones;

/// A word whose units of sixteen bits are each one.
const _ones16 = 0x0001000100010001;

int _unitAt(String text, int index) =>
    isNarrow(text) ? narrowUnitAt(text, index) : wideUnitAt(text, index);

/// A word in which the lowest top bit marks the first byte of [word] that is
/// [value].
int _marks(int word, int value) {
  final difference = word ^ value * _ones;
  return difference - _ones & ~difference;
}

/// The first unit of [text] from [at] on that a JSON string cannot hold as it
/// is, or [end]: a quote, a backslash or a control character.
int _plainEnd(String text, int at, int end) {
  if (isNarrow(text)) {
    for (; at + 8 <= end; at += 8) {
      final word = textWordAt(text, at);
      final marks =
          (_marks(word, 0x22) |
              _marks(word, 0x5c) |
              word - 0x20 * _ones & ~word) &
          _tops;
      if (marks != 0) return at + (trailingZeros(marks) >>> 3);
    }
  }
  while (at < end && !_isSpecial(_unitAt(text, at))) {
    at++;
  }
  return at;
}

bool _isSpecial(int unit) => unit < 0x20 || unit == 0x22 || unit == 0x5c;

bool _isHighSurrogate(int unit) => unit & 0xfc00 == 0xd800;
bool _isLowSurrogate(int unit) => unit & 0xfc00 == 0xdc00;
