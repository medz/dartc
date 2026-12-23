part of 'core.dart';

/// Builds text from its parts. The parts are written to one block, which holds
/// one byte for each unit until a unit needs two.
class StringBuffer implements StringSink {
  /// The block of narrow units, with [_slack] more than it can hold.
  NarrowText _narrow;

  /// The block once a unit is above 0xff.
  WideText? _wide;

  /// The units that the block in use can hold.
  int _capacity;
  int _length = 0;

  /// Lets a write of eight units begin at any that the block can hold.
  static const _slack = 7;
  static const _initial = 32 - _slack;

  StringBuffer([Object content = ""])
    : _capacity = _initial,
      _narrow = NarrowText(_initial + _slack) {
    write(content);
  }

  /// A buffer for text that is likely to have [capacity] units.
  StringBuffer._(int capacity)
    : _capacity = capacity,
      _narrow = NarrowText(capacity + _slack);

  int get length => _length;
  bool get isEmpty => _length == 0;
  bool get isNotEmpty => _length != 0;

  void write(Object? object) {
    if (object is int) {
      _writeInt(object);
    } else {
      _writeText(object is String ? object : object.toString());
    }
  }

  void _writeInt(int value) {
    final at = _length;
    if (_wide != null || !isIndex(value, _eightDigits) || at + 8 > _capacity) {
      return _writeText(_intText(value));
    }
    // The first digit is the lowest byte, and a zero has one too.
    final digits = _digitsOf(value),
        zeros = trailingZeros(digits | 1 << 56) & 56;
    _narrow.setWord(at, (digits | 0x3030303030303030) >>> zeros);
    _length = at + 8 - (zeros >> 3);
  }

  void _writeText(String text) {
    final at = _length, count = textBytes(text), end = at + count;
    // More than the words of a cache line are worth a call that moves them.
    if (_wide != null || !isNarrow(text) || count > 64 || end > _capacity) {
      rare();
      return _writeBetween(text, 0, text.length);
    }
    final narrow = _narrow;
    for (var i = 0; at + i < end; i += 8) {
      narrow.setWord(at + i, textWordAt(text, i));
    }
    _length = end;
  }

  void writeCharCode(int charCode) {
    if (charCode >>> 8 == 0 && _wide == null) {
      if (_length == _capacity) {
        rare();
        _grow(_length + 1);
      }
      _narrow[_length++] = charCode;
    } else {
      _writeText(_textOfCode(charCode));
    }
  }

  void writeAll(Iterable<dynamic> objects, [String separator = ""]) {
    var isFirst = true;
    for (final Object? object in objects) {
      if (!isFirst) _writeText(separator);
      isFirst = false;
      write(object);
    }
  }

  void writeln([Object? obj = ""]) {
    write(obj);
    writeCharCode(0x0a);
  }

  void clear() {
    _length = 0;
    if (_wide != null) {
      _wide = null;
      _capacity = _initial;
      _narrow = NarrowText(_initial + _slack);
    }
  }

  /// Writes the units of [text] from [start] to [end].
  void _writeBetween(String text, int start, int end) {
    final count = end - start, at = _length;
    if (at + count > _capacity) {
      rare();
      _grow(at + count);
    }
    _length = at + count;
    if (_wide == null) {
      if (isNarrow(text)) {
        _narrow.copyText(at, text, start, count);
        return;
      }
      if (_isNarrowBetween(text, start, end)) {
        _copyNarrow(_narrow, at, text, start, count);
        return;
      }
      _widen(at);
    }
    _wide!.copyText(at, text, start, count);
  }

  /// Makes room for at least [length] units, and for twice as many as before,
  /// so that writing takes constant time for each unit.
  void _grow(int length) {
    final capacity = length > 2 * _capacity ? length : 2 * _capacity;
    _capacity = capacity;
    if (_wide case final wide?) {
      _wide = WideText(capacity)..copy(0, wide, 0, _length);
    } else {
      _narrow = NarrowText(capacity + _slack)..copy(0, _narrow, 0, _length);
    }
  }

  /// Moves the first [count] units to a wide block.
  void _widen(int count) {
    final wide = _wide = WideText(_capacity), narrow = _narrow;
    for (var i = 0; i < count; i++) {
      wide[i] = narrow[i];
    }
    _narrow = NarrowText(0);
  }

  String toString() {
    if (_length == 0) return '';
    if (_wide case final wide?) {
      return (WideText(_length)..copy(0, wide, 0, _length)).finish();
    }
    return (NarrowText(_length)..copy(0, _narrow, 0, _length)).finish();
  }
}
