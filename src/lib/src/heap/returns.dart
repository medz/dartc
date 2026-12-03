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
  final site = offset << scale, page = offset >> pageBits, pages = header >> 3;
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
