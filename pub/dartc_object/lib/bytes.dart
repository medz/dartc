/// Writes numbers and text into the formats of files.
library;

import 'dart:convert';
import 'dart:typed_data';

/// A growing byte sequence with fixed-width integers.
final class ByteWriter(final Endian endian) {
  final _bytes = BytesBuilder(copy: false);

  int get length => _bytes.length;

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

  Uint8List finish() => _bytes.toBytes();
}

/// The file offset and the chunks of a section, in order.
typedef ByteSection = (int, Iterable<Uint8List>);

/// The layout fixes the file size before any section needs to be emitted.
final class ByteImage(final Iterable<Uint8List> parts, final int length) {
  new layout(int length, Iterable<ByteSection> sections)
    : this(_place(length, sections), length);

  static Iterable<Uint8List> _place(
    int length,
    Iterable<ByteSection> sections,
  ) sync* {
    var cursor = 0;
    for (final (offset, chunks) in sections) {
      if (offset != cursor) yield Uint8List(offset - cursor);
      cursor = offset;
      for (final chunk in chunks) {
        if (chunk.isNotEmpty) yield chunk;
        cursor += chunk.length;
      }
    }
    if (cursor != length) yield Uint8List(length - cursor);
  }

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
