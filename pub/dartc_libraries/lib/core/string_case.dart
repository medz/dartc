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
    : _mappedText(text, ranges, first);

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

/// As [_withCase], unit by unit. Both characters of a pair take as many units.
String _mappedText(String text, List<int> ranges, int first) {
  final length = text.length, result = WideText(length);
  // The range of the last letter, and what lies from its start to the next one.
  var range = 0, start = 0, end = 0;
  var all = 0, hasChanged = false;
  for (var i = 0; i < length; i++) {
    final unit = _unitAt(text, i);
    var mapped = unit;
    if (unit < 0x80) {
      if (unit >= first && unit < first + 26) mapped = unit ^ 0x20;
    } else {
      final code = _isHighSurrogate(unit) ? _codeAt(text, i) : unit;
      if (code < start || code >= end) {
        final next = _rangesUpTo(code, ranges);
        range = next == 0 ? 0 : ranges[next - 1];
        start = range >> 40;
        end = next == ranges.length ? 0x110000 : ranges[next] >> 40;
      }
      mapped = _moved(code, range);
      if (code > 0xffff) {
        hasChanged |= mapped != code;
        result[i++] = _highSurrogate(mapped);
        result[i] = _lowSurrogate(mapped);
        all = 0xffff;
        continue;
      }
    }
    hasChanged |= mapped != unit;
    all |= mapped;
    result[i] = mapped;
  }
  if (!hasChanged) return text;
  if (all > 0xff) return result.finish();
  final narrow = NarrowText(length);
  for (var i = 0; i < length; i++) {
    narrow[i] = result[i];
  }
  return narrow.finish();
}

/// The character of [text] at [index], whose unit there starts a pair.
int _codeAt(String text, int index) {
  final high = _unitAt(text, index);
  if (index + 1 == text.length) return high;
  final low = _unitAt(text, index + 1);
  return _isLowSurrogate(low) ? _codeOfPair(high, low) : high;
}

/// The character that [code] maps to in [ranges], or [code] itself.
int _mappedCode(int code, List<int> ranges) {
  final next = _rangesUpTo(code, ranges);
  return next == 0 ? code : _moved(code, ranges[next - 1]);
}

/// How many of [ranges] do not start after [code].
int _rangesUpTo(int code, List<int> ranges) {
  var low = 0, high = ranges.length;
  while (low < high) {
    final middle = low + high >> 1;
    if (ranges[middle] >> 40 <= code) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low;
}

/// What [range], the last one that does not start after [code], makes of it.
int _moved(int code, int range) {
  final distance = code - (range >> 40), step = range >> 22 & 1;
  return distance & step == 0 && distance >> step < (range >> 23 & 0xffff)
      ? code + range.toSigned(22)
      : code;
}
