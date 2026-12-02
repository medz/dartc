import 'dart:typed_data';

/// Shared integer widths are fixed independently of the target machine.
Uint8List words(Iterable<int> values) {
  final a = values is List<int> ? values : values.toList();
  final b = ByteData(a.length * 4);
  for (final (i, v) in a.indexed) {
    b.setUint32(i * 4, v, Endian.little);
  }
  return b.buffer.asUint8List();
}
