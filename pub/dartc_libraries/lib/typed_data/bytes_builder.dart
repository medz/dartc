part of 'views.dart';

/// Collects bytes into one list.
abstract interface class BytesBuilder {
  factory({bool copy = true}) => copy ? _CopyingBuilder() : _KeepingBuilder();

  void add(List<int> bytes);
  void addByte(int byte);
  Uint8List takeBytes();
  Uint8List toBytes();
  int get length;
  bool get isEmpty;
  bool get isNotEmpty;
  void clear();
}

/// Copies what it is given into a buffer that doubles when it is full.
final class _CopyingBuilder() implements BytesBuilder {
  var _buffer = Uint8List(0);
  var _length = 0;

  @override
  int get length => _length;

  @override
  bool get isEmpty => _length == 0;

  @override
  bool get isNotEmpty => _length != 0;

  @override
  void add(List<int> bytes) {
    final end = _length + bytes.length;
    if (end > _buffer.length) _grow(end);
    _buffer.setRange(_length, end, bytes);
    _length = end;
  }

  @override
  void addByte(int byte) {
    if (_length == _buffer.length) _grow(_length + 1);
    _buffer[_length++] = byte;
  }

  void _grow(int needed) {
    // Nobody sees what is after the length before [takeBytes] clears it.
    final grown = unsetBytes(math.max(math.max(needed, 256), 2 * _length));
    grown.setRange(0, _length, _buffer);
    _buffer = grown;
  }

  @override
  Uint8List takeBytes() {
    _buffer.fillRange(_length, _buffer.length, 0);
    final bytes = Uint8List.sublistView(_buffer, 0, _length);
    clear();
    return bytes;
  }

  @override
  Uint8List toBytes() => _buffer.sublist(0, _length);

  @override
  void clear() {
    _buffer = Uint8List(0);
    _length = 0;
  }
}

/// Keeps the lists it is given and joins them when asked.
final class _KeepingBuilder() implements BytesBuilder {
  final _parts = <Uint8List>[];
  var _length = 0;

  @override
  int get length => _length;

  @override
  bool get isEmpty => _length == 0;

  @override
  bool get isNotEmpty => _length != 0;

  @override
  void add(List<int> bytes) {
    final part = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    _parts.add(part);
    // Reading a list may change its length.
    _length += part.length;
  }

  @override
  void addByte(int byte) => add(Uint8List(1)..[0] = byte);

  @override
  Uint8List takeBytes() {
    final bytes = _parts.length == 1 ? _parts.single : toBytes();
    clear();
    return bytes;
  }

  @override
  Uint8List toBytes() {
    final bytes = unsetBytes(_length);
    var at = 0;
    for (final part in _parts) {
      bytes.setRange(at, at += part.length, part);
    }
    return bytes;
  }

  @override
  void clear() {
    _parts.clear();
    _length = 0;
  }
}
