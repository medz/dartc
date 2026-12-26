part of 'core.dart';

/// The units of a text as a list that cannot change.
final class _CodeUnits extends ListBase<int> implements List<int> {
  final String _text;

  _CodeUnits(this._text);

  int get length => _text.length;
  int operator [](int index) => _text.codeUnitAt(index);

  set length(int newLength) => _refuse();
  void operator []=(int index, int value) => _refuse();

  static Never _refuse() =>
      throw UnsupportedError('Cannot modify an unmodifiable list');

  Iterator<int> get iterator => _UnitIterator(_text);
}

/// Goes through the units of a string, which cannot change meanwhile.
final class _UnitIterator implements Iterator<int> {
  final String _text;
  final int _length;
  int _next = 0;
  int current = 0;

  _UnitIterator(this._text) : _length = _text.length;

  bool moveNext() {
    final text = _text, next = _next;
    if (next >= _length) return false;
    current = isNarrow(text)
        ? narrowUnitAt(text, next)
        : wideUnitAt(text, next);
    _next = next + 1;
    return true;
  }
}

/// The Unicode code points of [string]. A surrogate without its other half
/// counts as one.
final class Runes extends Iterable<int> {
  final String string;

  Runes(this.string);

  RuneIterator get iterator => RuneIterator(string);

  int get last {
    final runes = RuneIterator.at(string, string.length);
    if (!runes.movePrevious()) throw StateError('No element');
    return runes.current;
  }
}

/// Moves over the runes of [string] in both directions.
final class RuneIterator implements Iterator<int> {
  final String string;

  /// The current rune, and the units from its start to its end. Without a
  /// current rune both are where it would be.
  int _current = -1;
  int _start;
  int _end;

  RuneIterator(this.string) : _start = 0, _end = 0;

  RuneIterator.at(this.string, int index) : _start = index, _end = index {
    _checkBoundary(index);
  }

  void _checkBoundary(int index) {
    RangeError.checkValueInInterval(index, 0, string.length, 'index');
    if (index > 0 &&
        index < string.length &&
        _isHighSurrogate(_unitAt(string, index - 1)) &&
        _isLowSurrogate(_unitAt(string, index))) {
      throw ArgumentError('Index inside a surrogate pair: $index');
    }
  }

  int get current => _current;
  int get rawIndex => _current < 0 ? -1 : _start;
  int get currentSize => _end - _start;
  String get currentAsString => _textBetween(string, _start, _end);

  /// Moves to the rune at [rawIndex].
  set rawIndex(int rawIndex) {
    IndexError.check(rawIndex, string.length, name: 'rawIndex');
    reset(rawIndex);
    moveNext();
  }

  void reset([int rawIndex = 0]) {
    _checkBoundary(rawIndex);
    _start = _end = rawIndex;
    _current = -1;
  }

  bool moveNext() {
    final start = _start = _end;
    if (start == string.length) {
      _current = -1;
      return false;
    }
    if (isNarrow(string)) {
      _current = narrowUnitAt(string, start);
      _end = start + 1;
      return true;
    }
    final unit = _current = wideUnitAt(string, start);
    _end = start + 1;
    if (_isHighSurrogate(unit) && _end < string.length) {
      final next = _unitAt(string, _end);
      if (_isLowSurrogate(next)) {
        _current = _codeOfPair(unit, next);
        _end++;
      }
    }
    return true;
  }

  bool movePrevious() {
    final end = _end = _start;
    if (end == 0) {
      _current = -1;
      return false;
    }
    final unit = _current = _unitAt(string, end - 1);
    _start = end - 1;
    if (_isLowSurrogate(unit) && _start > 0) {
      final before = _unitAt(string, _start - 1);
      if (_isHighSurrogate(before)) {
        _current = _codeOfPair(before, unit);
        _start--;
      }
    }
    return true;
  }
}
