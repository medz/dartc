import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';

import 'unsupported.dart';

/// The stack words holding references while a call is made.
///
/// [returnOffset] is where the call returns to, from the start of the code;
/// [offsets] are from the caller's frame address.
final class StackMap._(final int returnOffset, final List<int> offsets) {
  new(int returnOffset, Iterable<int> offsets)
    : this._(returnOffset, .unmodifiable(offsets));

  StackMap at(int pc) => StackMap._(pc, offsets);
}

/// Where the call returning to [returnOffset] continues if it throws.
///
/// The code at [target] finds its frame's address, the exception and the trace
/// in registers. Offsets are from the start of the code.
final class const ThrowTarget(final int returnOffset, final int target);

/// Encodes [targets], which are sorted, for the runtime to search: their count
/// and the two offsets of each, as 32-bit words.
Uint8List encodeThrowTargets(List<ThrowTarget> targets) {
  final data = ByteData((1 + targets.length * 2) * 4)
    ..setInt32(0, targets.length, .little);
  for (final (i, ThrowTarget(:returnOffset, :target)) in targets.indexed) {
    data
      ..setInt32(4 + i * 8, returnOffset, .little)
      ..setInt32(8 + i * 8, target, .little);
  }
  return data.buffer.asUint8List();
}

/// Encodes [maps], which are sorted, for the runtime to search.
///
/// A word for the number of 256-byte code pages is followed by the byte
/// offset of each page in the index and one past its end. Each call gives
/// the distance from the previous call (from the page start for its first).
/// The low six bits hold the distance, or 63 if it follows as a whole byte.
/// The high two bits give the width of the record's word offset: 0 (the
/// empty record), 1, 2 or 4 bytes, least significant first.
///
/// After padding to four bytes come the shared root records. Each holds a
/// count and that many signed frame offsets in units of eight bytes. They
/// take 16 bits each, or a word each when the count's high bit is set.
Uint8List encodeStackMaps(List<StackMap> maps) {
  final starts = <int>[],
      index = <int>[],
      records = <int>[if (maps.isNotEmpty) 0];
  final places = <String, int>{};
  var previous = 0;
  for (final StackMap(:returnOffset, :offsets) in maps) {
    final page = returnOffset >> 8;
    if (page >= starts.length) {
      while (starts.length <= page) {
        starts.add(index.length);
      }
      previous = page << 8;
    }
    final at = offsets.isEmpty
        ? 0
        : places.putIfAbsent('$offsets', () {
            final at = records.length;
            records.addAll(_recordOf(offsets));
            return at;
          });
    final width = switch (at) {
      0 => 0,
      < 256 => 1,
      < 65536 => 2,
      _ => 3,
    };
    final delta = returnOffset - previous;
    index.add(width << 6 | (delta < 63 ? delta : 63));
    if (delta >= 63) index.add(delta);
    for (var i = 0; i < (width == 3 ? 4 : width); i++) {
      index.add(at >> (8 * i) & 0xff);
    }
    previous = returnOffset;
  }
  final header = [starts.length, ...starts, index.length];
  final recordStart = (header.length * 4 + index.length + 3) & ~3;
  final data = ByteData(recordStart + records.length * 4);
  for (final (i, word) in header.indexed) {
    data.setUint32(i * 4, word, .little);
  }
  final bytes = data.buffer.asUint8List();
  bytes.setAll(header.length * 4, index);
  for (final (i, word) in records.indexed) {
    data.setUint32(recordStart + i * 4, word, .little);
  }
  return bytes;
}

List<int> _recordOf(List<int> offsets) {
  final words = [for (final offset in offsets) offset ~/ 8];
  // The count has 15 bits.
  if (words.length >= 0x8000) {
    throw EmitUnsupported(stackMapSymbol, 'so many values in a call');
  }
  final isShort = words.every((word) => word >= -0x8000 && word < 0x8000);
  if (!isShort) return [0x8000 | words.length, ...words];
  final halves = [words.length, ...words, 0];
  return [
    for (var i = 0; i + 1 < halves.length; i += 2)
      (halves[i + 1] & 0xffff) << 16 | halves[i] & 0xffff,
  ];
}
