part of 'convert.dart';

/// An object that is being written inside [outer].
final class _Open(final Object object, final _Open? outer);

/// Writes an object as JSON to a block of bytes. A subclass tells what happens
/// when it is full and how units that need more than a byte are written.
abstract base class _JsonWriter(
  final String? _indent,
  final Object? Function(dynamic object)? _toEncodable,

  /// The block, which has [_size] bytes.
  var Bytes _bytes,
  var int _size,

  /// The bits of a word that no text has which is written as it is.
  final int _foreign,
) {
  /// How many bytes of the block are written.
  int _used = 0;

  /// The objects around the one being written, to find one inside itself.
  _Open? _open;
  int _level = 0;

  /// Makes room for [count] bytes more if it can, and at least for one.
  void _makeRoom(int count);

  /// Writes the text of [source] from [start] to [end].
  void _writeSlice(String source, int start, int end);

  /// What is written so far, if it is still there.
  String? get _partial;

  /// Writes one unit, which is below 0x80.
  void _writeUnit(int unit) {
    if (_used == _size) {
      rare();
      _makeRoom(1);
    }
    _bytes.set8(_used++, unit);
  }

  /// Writes [text], whose units are below 0x80.
  void _writeAscii(String text) {
    final count = text.length, at = _used;
    if (at + count + 7 > _size) {
      rare();
      return _writeSlice(text, 0, count);
    }
    final bytes = _bytes;
    for (var i = 0; i < count; i += 8) {
      bytes.set64(at + i, textWordAt(text, i));
    }
    _used = at + count;
  }

  void _writeNumber(num number) {
    if (number is int && isIndex(number, eightDigits) && _used + 8 <= _size) {
      final digits = digitsOf(number), zeros = zeroBits(digits);
      _bytes.set64(_used, (digits | 0x3030303030303030) >>> zeros);
      _used += 8 - (zeros >> 3);
    } else {
      _writeAscii(number.toString());
    }
  }

  /// Writes [object], which [source] was converted to if there is one.
  void write(Object? object, [Object? source]) {
    switch (object) {
      case String():
        _writeString(object);
      case num() when object.isFinite:
        _writeNumber(object);
      case bool():
        _writeAscii(object ? 'true' : 'false');
      case null:
        _writeAscii('null');
      case List():
        _writeList(object);
      case Map() when _hasNames(object):
        _writeMap(object);
      default:
        if (source != null) _refuse(source, null);
        _writeConverted(object);
    }
  }

  void _writeConverted(Object object) {
    _enter(object);
    final Object? converted;
    try {
      converted = switch (_toEncodable) {
        final convert? => convert(object),
        null => (object as dynamic).toJson(),
      };
    } catch (cause) {
      _refuse(object, cause);
    }
    write(converted, object);
    _leave();
  }

  Never _refuse(Object object, Object? cause) =>
      throw JsonUnsupportedObjectError(
        object,
        cause: cause,
        partialResult: _partial,
      );

  static bool _hasNames(Map<Object?, Object?> map) =>
      map is Map<String, Object?> || map.keys.every((key) => key is String);

  void _enter(Object object) {
    for (var outer = _open; outer != null; outer = outer.outer) {
      if (identical(outer.object, object)) throw JsonCyclicError(object);
    }
    _open = _Open(object, _open);
  }

  void _leave() => _open = _open!.outer;

  void _writeList(List<Object?> list) {
    _enter(list);
    _writeUnit(0x5b);
    _level++;
    for (var i = 0; i < list.length; i++) {
      if (i > 0) _writeUnit(0x2c);
      if (_indent case final indent?) _startLine(indent);
      write(list[i]);
    }
    _level--;
    if (_indent case final indent? when list.isNotEmpty) _startLine(indent);
    _writeUnit(0x5d);
    _leave();
  }

  void _writeMap(Map<Object?, Object?> map) {
    _enter(map);
    _writeUnit(0x7b);
    _level++;
    var isFirst = true;
    map.forEach((key, value) {
      if (!isFirst) _writeUnit(0x2c);
      isFirst = false;
      if (_indent case final indent?) _startLine(indent);
      _writeString(key as String);
      if (_indent == null) {
        _writeUnit(0x3a);
      } else {
        _writeAscii(': ');
      }
      write(value);
    });
    _level--;
    if (_indent case final indent? when !isFirst) _startLine(indent);
    _writeUnit(0x7d);
    _leave();
  }

  void _startLine(String indent) {
    _writeUnit(0x0a);
    for (var i = 0; i < _level; i++) {
      _writeSlice(indent, 0, indent.length);
    }
  }

  /// Most texts need no escape, and their words go from one block to the other
  /// as they are.
  void _writeString(String text) {
    final count = text.length, at = _used + 1, bytes = _bytes;
    // The last word that is written ends up to seven bytes after the text.
    if (!isNarrow(text) || at + count + 8 > _size) {
      rare();
      return _writeEscaped(text);
    }
    bytes.set8(at - 1, 0x22);
    for (var i = 0; i < count; i += 8) {
      final word = textWordAt(text, i);
      final marks = _specialMarks(word) | word & _foreign;
      // After the text are zeros, which have a mark.
      if (marks != 0 && i + (trailingZeros(marks) >>> 3) < count) {
        rare();
        return _writeEscaped(text);
      }
      bytes.set64(at + i, word);
    }
    bytes.set8(at + count, 0x22);
    _used = at + count + 1;
  }

  void _writeEscaped(String text) {
    _writeUnit(0x22);
    final end = text.length;
    for (var start = 0; ; start++) {
      final at = _unescapedEnd(text, start, end);
      _writeSlice(text, start, at);
      if (at == end) break;
      _writeEscape(_unitAt(text, at));
      start = at;
    }
    _writeUnit(0x22);
  }

  /// The first unit from [at] on that is written as an escape, or [end]. A
  /// surrogate without its other half is, since it has no form in UTF-8.
  static int _unescapedEnd(String text, int at, int end) {
    if (isNarrow(text)) return _plainEnd(text, at, end);
    for (; at < end; at++) {
      final unit = wideUnitAt(text, at);
      if (_isSpecial(unit) || isLowSurrogate(unit)) break;
      if (isHighSurrogate(unit)) {
        if (at + 1 == end || !isLowSurrogate(wideUnitAt(text, at + 1))) break;
        at++;
      }
    }
    return at;
  }

  void _writeEscape(int unit) {
    final letter = switch (unit) {
      0x08 => 0x62,
      0x09 => 0x74,
      0x0a => 0x6e,
      0x0c => 0x66,
      0x0d => 0x72,
      0x22 || 0x5c => unit,
      _ => 0x75,
    };
    _writeUnit(0x5c);
    _writeUnit(letter);
    if (letter != 0x75) return;
    for (var shift = 12; shift >= 0; shift -= 4) {
      final digit = unit >> shift & 0xf;
      _writeUnit(digit < 10 ? 0x30 + digit : 0x57 + digit);
    }
  }
}

final class _JsonTextWriter(
  String? indent,
  Object? Function(dynamic object)? toEncodable,
) extends _JsonWriter {
  /// What came before the units in the block, once a text was wide.
  StringBuffer? _before;

  this : super(indent, toEncodable, Bytes.unset(_initial), _initial, 0);

  static const _initial = 64;

  String get text => _before == null ? _units() : _moveUnits().toString();

  /// Puts the units in the block behind those before it.
  StringBuffer _moveUnits() {
    final before = (_before ??= StringBuffer())..write(_units());
    _used = 0;
    return before;
  }

  /// The text in the block.
  String _units() =>
      (NarrowText(_used)..copyBytes(0, _bytes, 0, _used)).finish();

  @override
  String? get _partial => text;

  @override
  void _makeRoom(int count) {
    _size = math.max(_used + count, 2 * _size);
    _bytes = Bytes.unset(_size)..copy(0, _bytes, 0, _used);
  }

  @override
  void _writeSlice(String source, int start, int end) {
    if (!isNarrow(source)) {
      return _moveUnits().write(source.substring(start, end));
    }
    final count = end - start;
    if (_used + count > _size) _makeRoom(count);
    _bytes.copyText(_used, source, start, count);
    _used += count;
  }
}

/// Gives pieces of [_size] bytes away and the rest when it is flushed.
final class _JsonUtf8Writer(
  String? indent,
  Object? Function(dynamic object)? toEncodable,
  var Uint8List _piece,
  final void Function(List<int> piece) _add,
) extends _JsonWriter {
  this : super(indent, toEncodable, bytesOf(_piece), _piece.length, _tops);

  @override
  String? get _partial => null;

  @override
  void _makeRoom(int count) => _startPiece();

  @override
  void _writeSlice(String source, int start, int end) {
    final length = utf8Length(source, start, end);
    if (_used + length <= _size) {
      writeUtf8(_bytes, _used, length, source, start, end);
      _used += length;
      return;
    }
    final all = Bytes.unset(length);
    writeUtf8(all, 0, length, source, start, end);
    for (var at = 0; at < length;) {
      final count = math.min(length - at, _size - _used);
      _bytes.copy(_used, all, at, count);
      _used += count;
      at += count;
      if (_used == _size) _startPiece();
    }
  }

  void _startPiece() {
    _add(_piece);
    _piece = Uint8List(_size);
    _bytes = bytesOf(_piece);
    _used = 0;
  }

  void flush() {
    if (_used > 0) _add(Uint8List.sublistView(_piece, 0, _used));
  }
}
