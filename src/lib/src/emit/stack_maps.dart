import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';

import 'unsupported.dart';

/// Where references are while a call is made.
///
/// [returnOffset] is where the call returns to, from the start of the code;
/// [offsets] are of stack words, from the caller's frame address. [registers]
/// has a bit for each preserved word register that holds a reference, and
/// [saved] one for each that the caller saved, in the order of the preserved
/// registers.
final class StackMap._(
  final int returnOffset,
  final List<int> offsets,
  final int registers,
  final int saved,
) {
  new(
    int returnOffset,
    Iterable<int> offsets, {
    int registers = 0,
    int saved = 0,
  }) : this._(returnOffset, .unmodifiable(offsets), registers, saved);

  StackMap at(int pc) => StackMap._(pc, offsets, registers, saved);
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
/// The header gives the page count, the number of preserved word registers,
/// the page size and PC scale. After the header
/// is the byte offset for each page and one past the end. The low two bits of
/// an index byte give the width of its record's word offset: 0 (the empty
/// record), 1, 2 or 4 bytes. The other bits give the scaled PC distance,
/// or 252 if the next byte holds the distance in units of four.
///
/// The aligned records start with a word of the two register masks, the saved
/// registers in the lower half, then the root count. A clear high bit in the
/// count selects signed 16-bit stack word offsets. If set, offsets are either
/// one-byte distances below the frame (in the same word as the count) or
/// signed 32-bit offsets in the following words.
Uint8List encodeStackMaps(
  List<StackMap> maps, {
  bool arm = false,
  int preserved = 0,
}) {
  final scale = arm ? 0 : 2;
  final pageBits = arm ? 9 : 8;
  final starts = <int>[],
      index = <int>[],
      records = <int>[
        if (maps.isNotEmpty) ...[0, 0],
      ];
  final places = <String, int>{};
  var previous = 0;
  for (final StackMap(:returnOffset, :offsets, :registers, :saved) in maps) {
    final site = returnOffset << scale, page = returnOffset >> pageBits;
    if (page >= starts.length) {
      while (starts.length <= page) {
        starts.add(index.length);
      }
      previous = page << (pageBits + scale);
    }
    final masks = registers << 16 | saved;
    final at = offsets.isEmpty && masks == 0
        ? 0
        : places.putIfAbsent('$masks $offsets', () {
            final at = records.length;
            records.addAll([masks, ..._recordOf(offsets)]);
            return at;
          });
    final width = switch (at) {
      0 => 0,
      < 256 => 1,
      < 65536 => 2,
      _ => 3,
    };
    final delta = site - previous;
    index.add((delta < 252 ? delta : 252) | width);
    if (delta >= 252) index.add(delta >> 2);
    for (var i = 0; i < (width == 3 ? 4 : width); i++) {
      index.add(at >> (8 * i) & 0xff);
    }
    previous = site;
  }
  final header = [
    starts.length << 7 | preserved << 3 | (pageBits - 8) << 2 | scale,
    ...starts,
    index.length,
  ];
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
  if (words.every((word) => word >= -255 && word < 0)) {
    final bytes = [
      words.length & 0xff,
      0x80 | words.length >> 8,
      for (final word in words) -word,
      0,
      0,
      0,
    ];
    return [
      for (var i = 0; i + 3 < bytes.length; i += 4)
        bytes[i] | bytes[i + 1] << 8 | bytes[i + 2] << 16 | bytes[i + 3] << 24,
    ];
  }
  final isShort = words.every((word) => word >= -0x8000 && word < 0x8000);
  if (!isShort) return [0x8000 | words.length, ...words];
  final halves = [words.length, ...words, 0];
  return [
    for (var i = 0; i + 1 < halves.length; i += 2)
      (halves[i + 1] & 0xffff) << 16 | halves[i] & 0xffff,
  ];
}
