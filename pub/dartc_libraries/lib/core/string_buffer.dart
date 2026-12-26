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
    _length = object is int
        ? _putInt(object, _length)
        : object is Utf8Piece
        ? _putUtf8(object, _length)
        : _putText(object is String ? object : object.toString(), _length);
  }

  // Each of these writes at the unit [at] and gives the length from then on.
  // Several writes in a row need [_length] only after the last one.

  int _putInt(int value, int at) {
    if (_wide != null || !isIndex(value, eightDigits) || at + 8 > _capacity) {
      return _putText(_intText(value), at);
    }
    final digits = digitsOf(value), zeros = zeroBits(digits);
    _narrow.setWord(at, (digits | 0x3030303030303030) >>> zeros);
    return at + 8 - (zeros >> 3);
  }

  int _putText(String text, int at) {
    final count = textBytes(text), end = at + count;
    // More than the words of a cache line are worth a call that moves them.
    if (_wide != null || !isNarrow(text) || count > 64 || end > _capacity) {
      rare();
      return _putBetween(text, 0, text.length, at);
    }
    final narrow = _narrow;
    for (var i = 0; at + i < end; i += 8) {
      narrow.setWord(at + i, textWordAt(text, i));
    }
    return end;
  }

  int _putUtf8(Utf8Piece piece, int at) {
    final Utf8Piece(:bytes, :end, :allowMalformed) = piece;
    var start = piece.start;
    final most = end - start;
    // Each unit comes from at least one byte.
    if (at + most > _capacity) {
      rare();
      _grow(at, at + most);
    }
    if (_wide case final wide?) {
      (at, start) = writeWideUtf8(wide, at, bytes, start, end, allowMalformed);
      piece.end = start;
      return at;
    }
    final plain = asciiEnd(bytes, start, end), prefix = plain - start;
    _narrow.copyBytes(at, bytes, start, prefix);
    (at, start) = writeNarrowUtf8(_narrow, at + prefix, bytes, plain, end);
    if (start == end) return at;
    piece.start = start;
    return _putText(piece.toString(), at);
  }

  /// Writes the [count] units in the bytes of [word], from the lowest one on.
  int _putWord(int word, int count, int at) {
    final end = at + count;
    if (end > _capacity) {
      rare();
      _grow(at, end);
    }
    if (_wide case final wide?) {
      rare();
      for (var i = 0; i < count; i++) {
        wide[at + i] = word >>> 8 * i & 0xff;
      }
    } else {
      _narrow.setWord(at, word);
    }
    return end;
  }

  void writeCharCode(int charCode) {
    if (charCode >>> 8 != 0 || _wide != null || _length == _capacity) {
      rare();
      return _writeCode(charCode);
    }
    _narrow[_length++] = charCode;
  }

  void _writeCode(int code) {
    if (_wide case final wide? when code >>> 16 == 0 && _length < _capacity) {
      wide[_length++] = code;
      return;
    }
    _length = _putText(_textOfCode(code), _length);
  }

  void writeAll(Iterable<dynamic> objects, [String separator = ""]) {
    var isFirst = true;
    for (final Object? object in objects) {
      if (!isFirst) _length = _putText(separator, _length);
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
  int _putBetween(String text, int start, int end, int at) {
    final count = end - start, length = at + count;
    if (length > _capacity) {
      rare();
      _grow(at, length);
    }
    if (_wide == null) {
      if (isNarrow(text)) {
        _narrow.copyText(at, text, start, count);
        return length;
      }
      if (_isNarrowBetween(text, start, end)) {
        _copyNarrow(_narrow, at, text, start, count);
        return length;
      }
      _widen(at);
    }
    _wide!.copyText(at, text, start, count);
    return length;
  }

  /// Makes room for [length] units, of which the first [used] stay, and for
  /// twice as many as before, so that writing takes constant time for each.
  void _grow(int used, int length) {
    final capacity = length > 2 * _capacity ? length : 2 * _capacity;
    _capacity = capacity;
    if (_wide case final wide?) {
      _wide = wide.grow(capacity, used, true);
    } else {
      _narrow = _narrow.grow(capacity + _slack, used, true);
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

  void _writeBetween(String text, int start, int end) {
    _length = _putBetween(text, start, end, _length);
  }

  String toString() {
    if (_length == 0) return '';
    if (_wide case final wide?) {
      return (WideText(_length)..copy(0, wide, 0, _length)).finish();
    }
    return (NarrowText(_length)..copy(0, _narrow, 0, _length)).finish();
  }
}
