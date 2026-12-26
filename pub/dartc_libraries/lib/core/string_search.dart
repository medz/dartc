part of 'core.dart';

/// Eight bytes with the value one, and four units with the value one.
const _ones8 = 0x0101010101010101;
const _ones16 = 0x0001000100010001;

int _unitAt(String text, int index) =>
    isNarrow(text) ? narrowUnitAt(text, index) : wideUnitAt(text, index);

/// The number of units that [a] and [b] begin with alike, up to [count], which
/// neither is shorter than.
int _commonLength(String a, String b, int count) {
  final narrow = isNarrow(a);
  if (narrow != isNarrow(b)) {
    var at = 0;
    while (at < count && _unitAt(a, at) == _unitAt(b, at)) {
      at++;
    }
    return at;
  }
  final shift = narrow ? 0 : 1, bytes = count << shift;
  for (var at = 0; at < bytes; at += 8) {
    final difference = textWordAt(a, at) ^ textWordAt(b, at);
    if (difference != 0) {
      final same = at + (trailingZeros(difference) >> 3) >> shift;
      return same < count ? same : count;
    }
  }
  return count;
}

/// Whether [text] has the units of [part] from [at] on.
bool _hasTextAt(String text, int at, String part) {
  if (classTag(text) != classTag(part)) {
    return !isNarrow(text) && _hasNarrowAt(text, at, part);
  }
  final from = isNarrow(text) ? at : 2 * at, bytes = textBytes(part);
  if (from + bytes > textBytes(text)) return false;
  final last = bytes - 8;
  if (last < 0) return bytes == 0 || _hasWordAt(text, from, part, 8 * bytes);
  for (var at = 0; at < last - 8; at += 16) {
    if (!_hasWordsAt(text, from, part, at, at + 8)) return false;
  }
  // They have some bytes again that the words before them have.
  return _hasWordsAt(text, from, part, last < 8 ? 0 : last - 8, last);
}

/// Whether the words of [part] at [first] and [second] are those of [text] as
/// far from [from].
bool _hasWordsAt(String text, int from, String part, int first, int second) =>
    textWordAt(text, from + first) ^ textWordAt(part, first) |
        textWordAt(text, from + second) ^ textWordAt(part, second) ==
    0;

/// Whether [text] has the [bits] of [part], more than none and less than 64,
/// from the byte at [from] on. It reads only words that begin in [text].
bool _hasWordAt(String text, int from, String part, int bits) {
  final before = 8 * from & 63, start = from & -8;
  var word = textWordAt(text, start) >>> before;
  if (before + bits > 64) {
    word |= textWordAt(text, start + 8) << 1 << (~before & 63);
  }
  return (word ^ textWordAt(part, 0)) << (-bits & 63) == 0;
}

/// As [_hasTextAt], where only [text] takes two bytes for each unit. The other
/// way round no unit above 0xff is in [text].
bool _hasNarrowAt(String text, int at, String part) {
  final count = part.length;
  if (at + count > text.length) return false;
  for (var i = 0; i < count; i++) {
    if (wideUnitAt(text, at + i) != narrowUnitAt(part, i)) return false;
  }
  return true;
}

bool _textEquals(String a, String b) {
  if (identical(a, b)) return true;
  final bytes = textBytes(a);
  if (bytes != textBytes(b) || classTag(a) != classTag(b)) return false;
  // What a last word has after the text is zero.
  for (var at = 0; at < bytes; at += 8) {
    if (textWordAt(a, at) != textWordAt(b, at)) return false;
  }
  return true;
}

/// The place of [text] among the [count] constants of the cases of a switch, no
/// two of which are equal, or -1.
int _placeAmong(Storage<String> cases, int count, String text) {
  final bytes = textBytes(text);
  var at = count - 1;
  for (; at >= 0; at--) {
    final other = cases[at];
    if (textBytes(other) == bytes && _textEquals(other, text)) break;
  }
  return at;
}

/// `==` where the left operand is a String or null.
bool _equalsText(String? a, Object? b) =>
    a == null ? b == null : b is String && _textEquals(a, b);

int _compareText(String a, String b) {
  final m = a.length, n = b.length, count = m < n ? m : n;
  final at = _commonLength(a, b, count);
  return at == count ? m - n : _unitAt(a, at) - _unitAt(b, at);
}

/// A String keeps its hash once it is known. Constants have theirs from the
/// compiler, which finds it in the same way.
int _textHash(String text) {
  final known = knownHash(text);
  if (known == 0) {
    rare();
    return _findHash(text);
  }
  return known;
}

int _findHash(String text) {
  final bytes = textBytes(text);
  var hash = bytes;
  for (var at = 0; at < bytes; at += 8) {
    hash = _mixed(hash, textWordAt(text, at));
  }
  hash = hash & 0x3fffffff | 0x40000000;
  keepHash(text, hash);
  return hash;
}

/// Multiplies by an odd word near 2^64 divided by the golden ratio, which
/// spreads each bit over the upper ones, and brings these down again.
int _mixed(int hash, int word) {
  final product = (hash ^ word) * -0x61c8864680b583eb;
  return product ^ product >>> 32;
}

int _indexOfText(String text, String part, int start) {
  final count = part.length, last = text.length - count;
  if (count == 0) return start;
  final first = _unitAt(part, 0);
  if (count == 1) return _indexOfUnit(text, first, start, text.length);
  for (var at = start; at <= last; at++) {
    at = _indexOfUnit(text, first, at, last + 1);
    if (at < 0) return -1;
    if (_hasTextAt(text, at, part)) return at;
  }
  return -1;
}

/// The index of the first [unit] of [text] from [start] to [end], or -1.
///
/// Subtracting one from each part of a word borrows into the top bit of the
/// first part that is zero, and into no part before it.
int _indexOfUnit(String text, int unit, int start, int end) {
  var at = start;
  if (isNarrow(text)) {
    if (unit > 0xff) return -1;
    final wanted = unit * _ones8;
    for (; at + 8 <= end; at += 8) {
      final word = textWordAt(text, at) ^ wanted;
      final zeros = word - _ones8 & ~word & _ones8 << 7;
      if (zeros != 0) return at + (trailingZeros(zeros) >> 3);
    }
    for (; at < end; at++) {
      if (narrowUnitAt(text, at) == unit) return at;
    }
    return -1;
  }
  final wanted = unit * _ones16;
  for (; at + 4 <= end; at += 4) {
    final word = textWordAt(text, 2 * at) ^ wanted;
    final zeros = word - _ones16 & ~word & _ones16 << 15;
    if (zeros != 0) return at + (trailingZeros(zeros) >> 4);
  }
  for (; at < end; at++) {
    if (wideUnitAt(text, at) == unit) return at;
  }
  return -1;
}

int _lastIndexOfText(String text, String part, int start) {
  final last = text.length - part.length;
  for (var at = start < last ? start : last; at >= 0; at--) {
    if (_hasTextAt(text, at, part)) return at;
  }
  return -1;
}

int _indexOfMatch(String text, Pattern pattern, int start) {
  final matches = pattern.allMatches(text, start).iterator;
  if (!matches.moveNext()) return -1;
  // A match can begin with the character that [start] is inside of.
  final found = matches.current.start;
  return found < start ? start : found;
}

int _lastIndexOfMatch(String text, Pattern pattern, int start) {
  for (var at = start; at >= 0; at--) {
    if (pattern.matchAsPrefix(text, at) != null) return at;
  }
  return -1;
}

/// Where [pattern] is found in [input] when it is itself a String.
final class _TextMatch implements Match {
  final int start;
  final String input;
  final String pattern;

  const _TextMatch(this.start, this.input, this.pattern);

  int get end => start + pattern.length;
  int get groupCount => 0;

  String? group(int group) =>
      group == 0 ? pattern : throw RangeError.range(group, 0, 0, 'group');
  String? operator [](int group) => this.group(group);
  List<String?> groups(List<int> groupIndices) => [
    for (final index in groupIndices) group(index),
  ];
}

final class _TextMatches extends Iterable<Match> {
  final String _input;
  final String _pattern;
  final int _start;

  _TextMatches(this._input, this._pattern, this._start);

  Iterator<Match> get iterator => _TextMatchIterator(_input, _pattern, _start);
}

final class _TextMatchIterator implements Iterator<Match> {
  final String _input;
  final String _pattern;

  /// Where the next search starts, which is after the end once none is found.
  int _next;
  _TextMatch? _current;

  _TextMatchIterator(this._input, this._pattern, this._next);

  bool moveNext() {
    final at = _next > _input.length
        ? -1
        : _indexOfText(_input, _pattern, _next);
    if (at < 0) {
      _next = _input.length + 1;
      _current = null;
      return false;
    }
    _next = _pattern.isEmpty ? at + 1 : at + _pattern.length;
    _current = _TextMatch(at, _input, _pattern);
    return true;
  }

  Match get current => _current as Match;
}
