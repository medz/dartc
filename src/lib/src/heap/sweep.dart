// Sweeping of blocks of cells, which each collection does when it ends.
import 'blocks.dart';
import 'cells.dart';
import 'heap_state.dart';
import 'machine.dart';

const _garbage = 0x5bad5bad5bad5bad;

/// Puts [block] on the list of all blocks.
void linkBlock(int block) {
  store64(block + nextBlockOffset, load64(heap + blocksOffset));
  store64(heap + blocksOffset, block);
}

/// Whether the last collection traced only young objects.
bool get _wasMinor => load64(heap + sweepMaskOffset) != 0;

/// Fills the cells of [cell] bytes from [first] whose bits are set in [dead]
/// with garbage, of the [left] that there are.
void _spoil(int first, int cell, int dead, int left) {
  while (dead != 0) {
    final at = first + trailingZeros(dead) * cell;
    if (at >= first + left * cell) return;
    fillWords(at, cell, _garbage);
    store64(at, 0);
    dead &= dead - 1;
  }
}

/// Sweeps [block] and returns the bytes of its free cells.
///
/// Only its bitmaps change: allocation finds the free cells in them. Where
/// collecting always, freed cells are filled with garbage.
int sweptBytes(int block) {
  // What a sweep keeps is old, and young collections mark nothing old, so a
  // block that allocation did not use since then is as that sweep left it.
  final minor = _wasMinor;
  if (!minor || load64(block + offeredOffset) != 0) {
    final cell = load64(block + cellBytesOffset);
    final count = load64(block + cellCountOffset);
    for (var index = 0; index * 64 < count; index++) {
      // In use are what the collection marked, and after a young one also
      // what was old.
      final marks = block + marksOffset + index * 16, uses = marks + 8;
      final kept = minor ? load64(marks) | load64(uses) : load64(marks);
      if (collectsAlways()) {
        _spoil(
          firstCell(block) + index * 64 * cell,
          cell,
          ~kept,
          count - index * 64,
        );
      }
      store64(uses, kept);
      store64(marks, 0);
    }
    // A young collection marks only cells that were free when the block was
    // last swept.
    final marked = load64(block + markedOffset) * cell;
    store64(
      block + freeBytesOffset,
      (minor ? load64(block + freeBytesOffset) : count * cell) - marked,
    );
    store64(block + markedOffset, 0);
    store64(block + offeredOffset, 0);
  }
  return load64(block + freeBytesOffset);
}

/// Keeps [block], where nothing was kept, for more cells until the next
/// collection, unless it is larger than [largestReused] or there is no more
/// room for it. Under stress none waits, so that what uses a freed block
/// faults.
void dropBlock(int block) {
  final bytes = load64(block + blockBytesOffset);
  var list = emptyOffset;
  if (bytes != sharedBlock) {
    final room = load64(heap + roomOffset) - bytes;
    if (bytes > largestReused || room < 0 || collectsAlways()) {
      return unmapBlock(block, bytes);
    }
    store64(heap + roomOffset, room);
    list = largeOffset;
  }
  store64(block + nextBlockOffset, load64(heap + list));
  store64(heap + list, block);
}
