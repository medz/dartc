part of 'convert.dart';

/// Writes an object as JSON to what a subclass collects.
abstract base class _JsonWriter(
  final String? _indent,
  final Object? Function(dynamic object)? _toEncodable,
) {
  /// The objects around the one being written, to find one inside itself.
  final _open = <Object?>[];
  int _level = 0;

  /// Writes the text of [source] from [start] to [end].
  void _writeSlice(String source, int start, int end);

  /// What is written so far, if it is still there.
  String? get _partial;

  void _writeText(String text) => _writeSlice(text, 0, text.length);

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
    _open.removeLast();
  }

  /// Whether [object] has a form of its own, which is then written.
  bool _writeEncodable(Object? object) {
    switch (object) {
      case String():
        _writeString(object);
      case num() when object.isFinite:
        _writeText(object.toString());
      case true:
        _writeText('true');
      case false:
        _writeText('false');
      case null:
        _writeText('null');
      case List():
        _enter(object);
        _writeList(object);
        _open.removeLast();
      case Map() when object.keys.every((key) => key is String):
        _enter(object);
        _writeMap(object);
        _open.removeLast();
      default:
        return false;
    }
    return true;
  }

  void _enter(Object? object) {
    for (final outer in _open) {
      if (identical(outer, object)) throw JsonCyclicError(object);
    }
    _open.add(object);
  }

  void _writeList(List<Object?> list) {
    if (list.isEmpty) return _writeText('[]');
    _writeText('[');
    _level++;
    for (var i = 0; i < list.length; i++) {
      if (i > 0) _writeText(',');
      _startLine();
      write(list[i]);
    }
    _level--;
    _startLine();
    _writeText(']');
  }

  void _writeMap(Map<Object?, Object?> map) {
    if (map.isEmpty) return _writeText('{}');
    _writeText('{');
    _level++;
    var isFirst = true;
    map.forEach((key, value) {
      if (!isFirst) _writeText(',');
      isFirst = false;
      _startLine();
      _writeString(key as String);
      _writeText(_indent == null ? ':' : ': ');
      write(value);
    });
    _level--;
    _startLine();
    _writeText('}');
  }

  void _startLine() {
    final indent = _indent;
    if (indent == null) return;
    _writeText('\n');
    for (var i = 0; i < _level; i++) {
      _writeText(indent);
    }
  }

  void _writeString(String text) {
    _writeText('"');
    final end = text.length;
    var written = 0;
    for (var at = _unescapedEnd(text, 0, end); at < end;) {
      if (written < at) _writeSlice(text, written, at);
      _writeText(_escape(_unitAt(text, at)));
      written = at + 1;
      at = _unescapedEnd(text, written, end);
    }
    if (written < end) _writeSlice(text, written, end);
    _writeText('"');
  }

  /// The first unit from [at] on that is written as an escape, or [end]. A
  /// surrogate without its other half is, since it has no form in UTF-8.
  static int _unescapedEnd(String text, int at, int end) {
    if (isNarrow(text)) return _plainEnd(text, at, end);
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
  void _writeSlice(String source, int start, int end) =>
      _text.write(source.substring(start, end));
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
