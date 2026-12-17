import 'dart:convert';
import 'dart:typed_data';

/// A growing byte sequence with fixed-width integers.
final class ByteWriter(final Endian endian) {
  final _bytes = BytesBuilder(copy: false);

  final _parts = <Uint8List>[];
  int _sent = 0;

  int get length => _sent + _bytes.length;

  void _word(int size, void Function(ByteData data) write) {
    final data = ByteData(size);
    write(data);
    _bytes.add(data.buffer.asUint8List());
  }

  void u8(int value) => _word(1, (data) => data.setUint8(0, value));
  void u16(int value) => _word(2, (data) => data.setUint16(0, value, endian));
  void u32(int value) => _word(4, (data) => data.setUint32(0, value, endian));
  void u64(int value) => _word(8, (data) => data.setUint64(0, value, endian));

  void bytes(List<int> values) => _bytes.add(Uint8List.fromList(values));

  /// Keep a section separate so a stream can write it without copying.
  void view(Uint8List section) {
    if (section.isEmpty) return;
    _sent = length + section.length;
    if (_bytes.isNotEmpty) _parts.add(_bytes.takeBytes());
    _parts.add(section);
  }

  /// Writes [value] followed by zeros, filling exactly [size] bytes.
  void text(String value, int size) {
    final encoded = utf8.encode(value);
    if (encoded.length > size) throw ArgumentError.value(value, 'value');
    bytes(encoded);
    zeros(size - encoded.length);
  }

  void zeros(int count) => _bytes.add(Uint8List(count));

  /// Adds zeros up to the next multiple of [alignment].
  void align(int alignment) => zeros(-length % alignment);

  Uint8List finish() => _sent == 0 ? _bytes.toBytes() : image().bytes;

  /// A snapshot in file order. Only small runs between sections are joined.
  ByteImage image() =>
      ByteImage([..._parts, if (_bytes.isNotEmpty) _bytes.toBytes()], length);
}

/// File and in-memory callers consume the same complete sections.
final class ByteImage(final Iterable<Uint8List> parts, final int length) {
  Stream<Uint8List> get stream => Stream.fromIterable(parts);

  Uint8List get bytes {
    final output = Uint8List(length);
    var offset = 0;
    for (final part in parts) {
      output.setAll(offset, part);
      offset += part.length;
    }
    assert(offset == length);
    return output;
  }
}
