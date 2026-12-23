part of 'convert.dart';

/// An object that is being written inside [outer].
final class _Open(final Object? object, final _Open? outer);

/// Writes an object as JSON to what a subclass collects.
abstract base class _JsonWriter(
  final String? _indent,
  final Object? Function(dynamic object)? _toEncodable,
) {
  /// The objects around the one being written, to find one inside itself.
  _Open? _open;
  int _level = 0;

  /// Writes one unit, which is below 0x80.
  void _writeUnit(int unit);
  void _writeText(String text);

  /// Writes the text of [source] from [start] to [end].
  void _writeSlice(String source, int start, int end);
  void _writeNumber(num number);

  /// What is written so far, if it is still there.
  String? get _partial;

  void write(Object? object) {
    if (_writeEncodable(object)) return;
    _enter(object);
    final Object? converted;
    try {
      converted = switch (_toEncodable) {
        final convert? => convert(object),
        null => (object as dynamic).toJson(),
      };
    } catch (cause) {
      throw JsonUnsupportedObjectError(
        object,
        cause: cause,
        partialResult: _partial,
      );
    }
    if (!_writeEncodable(converted)) {
      throw JsonUnsupportedObjectError(object, partialResult: _partial);
    }
    _leave();
  }

  /// Whether [object] has a form of its own, which is then written.
  bool _writeEncodable(Object? object) {
    switch (object) {
      case String():
        _writeString(object);
      case num() when object.isFinite:
        _writeNumber(object);
      case bool():
        _writeText(object ? 'true' : 'false');
      case null:
        _writeText('null');
      case List():
        _enter(object);
        _writeList(object);
        _leave();
      case Map()
          when object is Map<String, Object?> ||
              object.keys.every((key) => key is String):
        _enter(object);
        _writeMap(object);
        _leave();
      default:
        return false;
    }
    return true;
  }

  void _enter(Object? object) {
    for (var outer = _open; outer != null; outer = outer.outer) {
      if (identical(outer.object, object)) throw JsonCyclicError(object);
    }
    _open = _Open(object, _open);
  }

  void _leave() => _open = _open!.outer;

  void _writeList(List<Object?> list) {
    if (list.isEmpty) return _writeText('[]');
    _writeUnit(0x5b);
    _level++;
    for (var i = 0; i < list.length; i++) {
      if (i > 0) _writeUnit(0x2c);
      if (_indent case final indent?) _startLine(indent);
      write(list[i]);
    }
    _level--;
    if (_indent case final indent?) _startLine(indent);
    _writeUnit(0x5d);
  }

  void _writeMap(Map<Object?, Object?> map) {
    if (map.isEmpty) return _writeText('{}');
    _writeUnit(0x7b);
    _level++;
    var isFirst = true;
    map.forEach((key, value) {
      if (!isFirst) _writeUnit(0x2c);
      isFirst = false;
      if (_indent case final indent?) _startLine(indent);
      _writeString(key as String);
      _writeUnit(0x3a);
      if (_indent != null) _writeUnit(0x20);
      write(value);
    });
    _level--;
    if (_indent case final indent?) _startLine(indent);
    _writeUnit(0x7d);
  }

  void _startLine(String indent) {
    _writeUnit(0x0a);
    for (var i = 0; i < _level; i++) {
      _writeText(indent);
    }
  }

  void _writeString(String text) {
    _writeUnit(0x22);
    final end = text.length, at = _unescapedEnd(text, 0, end);
    if (at == end) {
      _writeText(text);
    } else {
      rare();
      _writeEscaped(text, at, end);
    }
    _writeUnit(0x22);
  }

  /// Writes [text], whose first unit that needs an escape is [at].
  void _writeEscaped(String text, int at, int end) {
    var written = 0;
    while (at < end) {
      _writeSlice(text, written, at);
      _writeText(_escape(_unitAt(text, at)));
      written = at + 1;
      at = _unescapedEnd(text, written, end);
    }
    _writeSlice(text, written, end);
  }

  /// The first unit from [at] on that is written as an escape, or [end]. A
  /// surrogate without its other half is, since it has no form in UTF-8.
  static int _unescapedEnd(String text, int at, int end) {
    if (isNarrow(text)) return _narrowUnescapedEnd(text, at, end);
    for (; at < end; at++) {
      final unit = wideUnitAt(text, at);
      if (_isSpecial(unit) || _isLowSurrogate(unit)) break;
      if (_isHighSurrogate(unit)) {
        if (at + 1 == end || !_isLowSurrogate(wideUnitAt(text, at + 1))) break;
        at++;
      }
    }
    return at;
  }

  /// The words begin at multiples of eight, since [end] is that of the text.
  static int _narrowUnescapedEnd(String text, int at, int end) {
    // All bits of a byte before [at] are set, so that it has no mark.
    var before = ~(-1 << (8 * at & 56));
    for (var from = at & -8; from < end; from += 8) {
      final marks = _specialMarks(textWordAt(text, from) | before);
      if (marks != 0) return math.min(from + (trailingZeros(marks) >>> 3), end);
      before = 0;
    }
    return end;
  }

  static String _escape(int unit) => switch (unit) {
    0x08 => r'\b',
    0x09 => r'\t',
    0x0a => r'\n',
    0x0c => r'\f',
    0x0d => r'\r',
    0x22 => r'\"',
    0x5c => r'\\',
    _ => '\\u${unit.toRadixString(16).padLeft(4, '0')}',
  };
}

final class _JsonTextWriter(super._indent, super._toEncodable)
    extends _JsonWriter {
  final _text = StringBuffer();

  String get text => _text.toString();

  @override
  String? get _partial => text;

  @override
  void _writeUnit(int unit) => _text.writeCharCode(unit);

  @override
  void _writeText(String text) => _text.write(text);

  @override
  void _writeSlice(String source, int start, int end) =>
      _text.write(source.substring(start, end));

  @override
  void _writeNumber(num number) => _text.write(number);
}

/// Gives pieces of [_size] bytes away and the rest when it is flushed.
final class _JsonUtf8Writer(
  super._indent,
  super._toEncodable,
  final int _size,
  final void Function(List<int> piece) _add,
) extends _JsonWriter {
  late var _piece = Uint8List(_size);
  late var _bytes = bytesOf(_piece);
  int _used = 0;

  @override
  String? get _partial => null;

  @override
  void _writeUnit(int unit) {
    if (_used == _size) _startPiece();
    _bytes.set8(_used++, unit);
  }

  @override
  void _writeText(String text) => _writeSlice(text, 0, text.length);

  @override
  void _writeNumber(num number) => _writeText(number.toString());

  @override
  void _writeSlice(String source, int start, int end) {
    final length = _utf8Length(source, start, end);
    if (_used + length <= _size) {
      _writeUtf8(_bytes, _used, length, source, start, end);
      _used += length;
      return;
    }
    final all = Bytes(length);
    _writeUtf8(all, 0, length, source, start, end);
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
