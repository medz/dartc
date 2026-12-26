part of 'core.dart';

/// A sequence of UTF-16 code units. It keeps one byte for each unit if all of
/// them are below 0x100, and two otherwise.
abstract final class String implements Comparable<String>, Pattern {
  /// The units of [charCodes] from [start] to [end], or as many as there are.
  /// A code above 0xffff becomes two surrogates.
  factory String.fromCharCodes(
    Iterable<int> charCodes, [
    int start = 0,
    int? end,
  ]) => _textOfCodes(charCodes, start, end);

  factory String.fromCharCode(int charCode) => _textOfCode(charCode);

  external const factory String.fromEnvironment(
    String name, {
    String defaultValue = "",
  });

  external int get length;

  String operator [](int index) => _textOfUnit(codeUnitAt(index));

  int codeUnitAt(int index) {
    if (!isIndex(index, length)) throw _outOfRange(index);
    return _unitAt(this, index);
  }

  IndexError _outOfRange(int index) => IndexError.withLength(index, length);

  int get hashCode => _textHash(this);

  bool operator ==(Object other) => other is String && _textEquals(this, other);

  int compareTo(String other) => _compareText(this, other);

  bool get isEmpty => length == 0;

  bool get isNotEmpty => length != 0;

  bool endsWith(String other) =>
      other.length <= length && _hasTextAt(this, length - other.length, other);

  bool startsWith(Pattern pattern, [int index = 0]) {
    RangeError.checkValueInInterval(index, 0, length, 'index');
    return pattern is String
        ? _hasTextAt(this, index, pattern)
        : pattern.matchAsPrefix(this, index) != null;
  }

  int indexOf(Pattern pattern, [int start = 0]) {
    RangeError.checkValueInInterval(start, 0, length, 'start');
    return pattern is String
        ? _indexOfText(this, pattern, start)
        : _indexOfMatch(this, pattern, start);
  }

  int lastIndexOf(Pattern pattern, [int? start]) {
    final from = start ?? length;
    RangeError.checkValueInInterval(from, 0, length, 'start');
    return pattern is String
        ? _lastIndexOfText(this, pattern, from)
        : _lastIndexOfMatch(this, pattern, from);
  }

  bool contains(Pattern other, [int startIndex = 0]) {
    RangeError.checkValueInInterval(startIndex, 0, length, 'startIndex');
    return other is String
        ? _indexOfText(this, other, startIndex) >= 0
        : _indexOfMatch(this, other, startIndex) >= 0;
  }

  String operator +(String other) => _joinTwo(this, other);

  String substring(int start, [int? end]) =>
      _textBetween(this, start, RangeError.checkValidRange(start, end, length));

  String trim() {
    final end = _endOfText(this);
    return _textBetween(this, _startOfText(this, end), end);
  }

  String trimLeft() => _textBetween(this, _startOfText(this, length), length);

  String trimRight() => _textBetween(this, 0, _endOfText(this));

  String operator *(int times) => _repeatedText(this, times);

  /// Adds [padding] once for each unit that is missing from [width].
  String padLeft(int width, [String padding = ' ']) =>
      width <= length ? this : _repeatedText(padding, width - length) + this;

  String padRight(int width, [String padding = ' ']) =>
      width <= length ? this : this + _repeatedText(padding, width - length);

  String replaceFirst(Pattern from, String to, [int startIndex = 0]) {
    RangeError.checkValueInInterval(startIndex, 0, length, 'startIndex');
    return from is String
        ? _replaceFirstText(this, from, to, startIndex)
        : _replaceFirstMatch(this, from, (_) => to, startIndex);
  }

  String replaceFirstMapped(
    Pattern from,
    String replace(Match match), [
    int startIndex = 0,
  ]) {
    RangeError.checkValueInInterval(startIndex, 0, length, 'startIndex');
    return _replaceFirstMatch(this, from, replace, startIndex);
  }

  String replaceAll(Pattern from, String replace) => from is String
      ? _replaceText(this, from, replace)
      : _replaceMatches(this, from, (_) => replace);

  String replaceAllMapped(Pattern from, String Function(Match match) replace) =>
      _replaceMatches(this, from, replace);

  String replaceRange(int start, int? end, String replacement) => _replacedText(
    this,
    start,
    RangeError.checkValidRange(start, end, length),
    replacement,
  );

  List<String> split(Pattern pattern) => switch (pattern) {
    '' => [for (var i = 0; i < length; i++) _textOfUnit(_unitAt(this, i))],
    String() => _splitAtText(this, pattern),
    _ => _splitAtMatches(this, pattern),
  };

  String splitMapJoin(
    Pattern pattern, {
    String Function(Match)? onMatch,
    String Function(String)? onNonMatch,
  }) => _splitMapJoin(this, pattern, onMatch, onNonMatch);

  List<int> get codeUnits => _CodeUnits(this);

  Runes get runes => Runes(this);

  String toLowerCase() => _withCase(this, _lowerRanges, 0x41);

  String toUpperCase() => _withCase(this, _upperRanges, 0x61);

  Iterable<Match> allMatches(String string, [int start = 0]) {
    RangeError.checkValueInInterval(start, 0, string.length, 'start');
    return _TextMatches(string, this, start);
  }

  Match? matchAsPrefix(String string, [int start = 0]) {
    RangeError.checkValueInInterval(start, 0, string.length, 'start');
    return _hasTextAt(string, start, this)
        ? _TextMatch(start, string, this)
        : null;
  }

  String toString() => this;
}
