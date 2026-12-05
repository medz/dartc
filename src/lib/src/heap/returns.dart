import 'machine.dart';

/// The word for the call returning to [offset] in [table], or 0 if it has none.
///
/// A table is the number of its entries and, sorted, where a call returns to
/// and the word for it. All are 32 bits.
int findReturn(int table, int offset) {
  var low = 0, high = load32(table);
  while (low < high) {
    final middle = (low + high) >> 1, entry = table + 4 + middle * 8;
    final found = load32(entry);
    if (found == offset) return load32(entry + 4);
    if (found < offset) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return 0;
}

/// Where the record is for the call returning to [offset] in the stack maps
/// [table], or 0 if it has none. The compiler tells how they are encoded.
int findStackMap(int table, int offset) {
  final header = load32(table), scale = header & 3;
  final pageBits = 8 + (header >> 2 & 1);
  final site = offset << scale, page = offset >> pageBits, pages = header >> 7;
  if (offset < 0 || page >= pages) return 0;
  final starts = table + 4, index = starts + (pages + 1) * 4;
  var at = index + load32(starts + page * 4), pc = page << (pageBits + scale);
  final end = index + load32(starts + (page + 1) * 4);
  while (at < end) {
    final head = load8(at++), delta = head & 252, width = head & 3;
    pc += delta == 252 ? load8(at++) << 2 : delta;
    if (pc > site) return 0;
    final bytes = width == 3 ? 4 : width;
    if (pc == site) {
      final length = load32(starts + pages * 4);
      final records = index + ((length + 3) & ~3);
      final word = bytes == 0 ? 0 : load32(at) & ((1 << (8 * bytes)) - 1);
      return records + word * 4;
    }
    at += bytes;
  }
  return 0;
}

/// How many preserved word registers the functions of [table] may save.
int preservedCount(int table) => load32(table) >> 3 & 15;

/// The preserved word registers that hold references at the call of
/// [record], a bit each in the order that the compiler gives them.
int registerMask(int record) => load32(record) >> 16;

/// The preserved word registers that the function of [record] saved below
/// its frame address, the last of them nearest.
int savedMask(int record) => load32(record) & 0xffff;

/// How many slots of a frame hold references at the call of [record].
int slotCount(int record) => load32(record + 4) & 0x7fff;

/// Where slot [i] of the frame of [record] is, in words from the frame.
///
/// Records with bit 15 hold bytes below the frame where bits 16 and above are
/// set, and otherwise one 32-bit offset each. Others hold two 16-bit offsets
/// in each word, the first in the upper half of the first word.
int slotOffset(int record, int i) {
  final slots = record + 4, first = load32(slots);
  if (first & 0x8000 != 0) {
    if (first >> 16 != 0) return -load8(slots + 2 + i);
    return load32Signed(slots + (i + 1) * 4);
  }
  final word = load32Signed(slots + ((i + 1) >> 1) * 4);
  // The lower half keeps its sign where it is moved up and down.
  return i & 1 == 0 ? word >> 16 : word << 48 >> 48;
}
