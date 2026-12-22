part of 'core.dart';

/// Builds text from its parts. The parts are written to one block, which holds
/// one byte for each unit until a unit needs two.
class StringBuffer implements StringSink {
  NarrowText _narrow;

  /// The block once a unit is above 0xff.
  WideText? _wide;

  /// The units that the block in use can hold.
  int _capacity;
  int _length = 0;

  StringBuffer([Object content = ""])
    : _capacity = 32,
      _narrow = NarrowText(32) {
    write(content);
  }

  /// A buffer for text that is likely to have [capacity] units.
  StringBuffer._(int capacity)
    : _capacity = capacity,
      _narrow = NarrowText(capacity);

  int get length => _length;
  bool get isEmpty => _length == 0;
  bool get isNotEmpty => _length != 0;

  void write(Object? object) {
    if (object is int && _wide == null) {
      _writeInt(object);
    } else {
      final text = object is String ? object : object.toString();
      _writeBetween(text, 0, text.length);
    }
  }

  void _writeInt(int value) {
    final count = _intTextLength(value), end = _length + count;
    if (end > _capacity) {
      rare();
      _grow(end);
    }
    _writeIntText(_narrow, end, count, value);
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
      final text = _textOfCode(charCode);
      _writeBetween(text, 0, text.length);
    }
  }

  void writeAll(Iterable<dynamic> objects, [String separator = ""]) {
    var isFirst = true;
    for (final Object? object in objects) {
      if (!isFirst) _writeBetween(separator, 0, separator.length);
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
      _capacity = 32;
      _narrow = NarrowText(32);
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
      _narrow = NarrowText(capacity)..copy(0, _narrow, 0, _length);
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
