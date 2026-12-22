part of 'core.dart';

/// Whether no unit of [text] from [start] to [end] is above 0x7f.
bool _isAsciiBetween(String text, int start, int end) {
  if (!isNarrow(text)) return false;
  var at = start;
  for (; at + 8 <= end; at += 8) {
    if (textWordAt(text, at) & 0x80 * _ones8 != 0) return false;
  }
  for (; at < end; at++) {
    if (narrowUnitAt(text, at) > 0x7f) return false;
  }
  return true;
}

/// Maps each character of [text] by the simple mapping of Unicode in
/// [ranges], which moves the ASCII letters from [first] on to the other case.
String _withCase(String text, List<int> ranges, int first) =>
    _isAsciiBetween(text, 0, text.length)
    ? _asciiWithCase(text, first)
    : _mappedText(text, ranges);

String _asciiWithCase(String text, int first) {
  final length = text.length, result = NarrowText(length);
  // A byte below 0x80 reaches the top bit with the one sum but not with the
  // other if it lies between the two letters.
  final reaches = (0x80 - first) * _ones8, passes = (0x66 - first) * _ones8;
  var changed = 0, at = 0;
  for (; at + 8 <= length; at += 8) {
    final word = textWordAt(text, at);
    final letters = (word + reaches ^ word + passes) & 0x80 * _ones8;
    changed |= letters;
    result.setWord(at, word ^ letters >>> 2);
  }
  for (; at < length; at++) {
    final unit = narrowUnitAt(text, at);
    final isLetter = unit >= first && unit < first + 26;
    if (isLetter) changed = 1;
    result[at] = isLetter ? unit ^ 0x20 : unit;
  }
  return changed == 0 ? text : result.finish();
}

String _mappedText(String text, List<int> ranges) {
  final result = StringBuffer._(text.length), runes = RuneIterator(text);
  var hasChanged = false;
  while (runes.moveNext()) {
    final code = runes.current, mapped = _mappedCode(code, ranges);
    hasChanged |= mapped != code;
    result.writeCharCode(mapped);
  }
  return hasChanged ? result.toString() : text;
}

/// The character that [code] maps to in [ranges], or [code] itself.
int _mappedCode(int code, List<int> ranges) {
  // Find the last range that does not start after the character.
  var low = 0, high = ranges.length;
  while (low < high) {
    final middle = low + high >> 1;
    if (ranges[middle] >> 40 <= code) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  if (low == 0) return code;
  final range = ranges[low - 1], step = range >> 22 & 1;
  final distance = code - (range >> 40);
  return distance & step == 0 && distance >> step < (range >> 23 & 0xffff)
      ? code + range.toSigned(22)
      : code;
}
