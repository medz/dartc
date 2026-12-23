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

/// A word in which the lowest top bit marks the first byte of [word] that a
/// JSON string cannot hold as it is: a quote, a backslash or a control
/// character. With the second bit turned, a quote follows the control
/// characters, which keep their range, and a space is after it.
int _specialMarks(int word) =>
    ((word ^ 2 * _ones) - 0x21 * _ones | (word ^ 0x5c * _ones) - _ones) &
    ~word &
    _tops;

/// The first unit of [text] from [at] on that a JSON string cannot hold as it
/// is, or [end]. The branch for each unit of a short rest foretells where it
/// ends, so that what follows does not wait for it.
int _plainEnd(String text, int at, int end) {
  if (isNarrow(text)) {
    for (; at + 8 <= end; at += 8) {
      final marks = _specialMarks(textWordAt(text, at));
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
