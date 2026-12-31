part of '../dartc_runtime.dart';

final _units = heapFormat.payload, _size = heapFormat.count;
final _hash = heapFormat.offsetOf(0);

/// A String in read-only data: the layout of a heap String with zeroed
/// collector state, which the collector never visits outside its arena.
Uint8List stringConstant(String text, int tag) {
  final units = text.codeUnits;
  final wide = units.any((u) => u > 0xff);
  final size = units.length << (wide ? 1 : 0);
  final data = ByteData(_units + (size + 7 & -8))
    ..setUint32(0, tag, .little)
    ..setUint8(hashedPlace, 1)
    ..setUint64(_hash, _hashOf(units, wide ? 2 : 1), .little)
    ..setUint64(_size, size, .little);
  for (final (i, u) in units.indexed) {
    if (wide) {
      data.setUint16(_units + 2 * i, u, .little);
    } else {
      data.setUint8(_units + i, u);
    }
  }
  return data.buffer.asUint8List();
}

/// The hash that `String.hashCode` finds in the core library. It takes the
/// units eight bytes at a time, with zeros after the last.
int _hashOf(List<int> units, int width) {
  final bits = 8 * width, perWord = 8 ~/ width;
  var hash = units.length * width;
  for (var at = 0; at < units.length; at += perWord) {
    var word = 0;
    for (final (i, unit) in units.skip(at).take(perWord).indexed) {
      word |= unit << bits * i;
    }
    final product = (hash ^ word) * -0x61c8864680b583eb;
    hash = product ^ product >>> 32;
  }
  return hash & 0x3fffffff | 0x40000000;
}
