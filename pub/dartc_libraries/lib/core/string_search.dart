part of 'core.dart';

/// Eight bytes with the value one, and four units with the value one.
const _ones8 = 0x0101010101010101;
const _ones16 = 0x0001000100010001;

int _unitAt(String text, int index) =>
    isNarrow(text) ? narrowUnitAt(text, index) : wideUnitAt(text, index);

/// The number of units that are equal in [a] from [i] and [b] from [j], up to
/// [count].
int _commonLength(String a, int i, String b, int j, int count) {
  final narrow = isNarrow(a);
  if (narrow != isNarrow(b)) {
    var at = 0;
    while (at < count && _unitAt(a, i + at) == _unitAt(b, j + at)) {
      at++;
    }
    return at;
  }
  final shift = narrow ? 0 : 1;
  final bytes = count << shift, from = i << shift, to = j << shift;
  var at = 0;
  for (; at + 8 <= bytes; at += 8) {
    final difference = textWordAt(a, from + at) ^ textWordAt(b, to + at);
    if (difference != 0) {
      return at + (trailingZeros(difference) >> 3) >> shift;
    }
  }
  final rest = bytes - at;
  if (rest == 0) return count;
  final difference =
      _partOfWord(a, from + at, rest) ^ _partOfWord(b, to + at, rest);
  return difference == 0
      ? count
      : at + (trailingZeros(difference) >> 3) >> shift;
}

/// The [count] bytes of [text] from the byte at [at], at least one and less
/// than eight, and zeros above them. It reads whole words that begin before the
/// end of the text.
int _partOfWord(String text, int at, int count) {
  final before = at & 7;
  var word = textWordAt(text, at - before) >>> 8 * before;
  if (before + count > 8) {
    word |= textWordAt(text, at - before + 8) << 64 - 8 * before;
  }
  return word & (1 << 8 * count) - 1;
}

bool _hasTextAt(String text, int at, String part) {
  final count = part.length;
  return at + count <= text.length &&
      _commonLength(text, at, part, 0, count) == count;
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

int _compareText(String a, String b) {
  final m = a.length, n = b.length, count = m < n ? m : n;
  final at = _commonLength(a, 0, b, 0, count);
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
    if (_commonLength(text, at + 1, part, 1, count - 1) == count - 1) return at;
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
  return matches.moveNext() ? matches.current.start : -1;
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
