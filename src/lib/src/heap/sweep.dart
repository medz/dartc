// Sweeping of blocks of cells, which allocation does when it needs them.
import 'blocks.dart';
import 'cells.dart';
import 'heap_state.dart';
import 'layout.dart';
import 'machine.dart';

const _garbage = 0x5bad5bad5bad5bad;

int cellsEnd(int block, int bytes, int cell) =>
    block + firstCellOffset + divide(bytes - firstCellOffset, cell) * cell;

/// Puts [block] on the list of those swept.
void linkSwept(int block) {
  store64(block + nextBlockOffset, load64(heap + blocksOffset));
  store64(heap + blocksOffset, block);
}

/// Fills the cells of [block] that are not marked with garbage.
void spoilBlock(int block) {
  final mask = load64(heap + sweepMaskOffset);
  final cell = load64(block + cellBytesOffset);
  final end = load64(block + usedEndOffset);
  for (var at = block + firstCellOffset; at < end; at += cell) {
    final flags = load32(at + Objects.flagsOffset);
    if (flags & allocatedFlag != 0 && flags & mask == 0) {
      fillWords(at, cell, _garbage);
      store64(at, 0);
    }
  }
}

/// Sweeps [block] and puts it on the list of those swept, or gives it back if
/// nothing in it was marked, returning whether it is kept.
bool isSwept(int block) {
  final mask = load64(heap + sweepMaskOffset);
  // What a sweep keeps is old, and young collections mark nothing old, so a
  // block that allocation did not use since then is as that sweep left it.
  if (mask == markedFlag | oldFlag && load64(block + offeredOffset) == 0) {
    linkSwept(block);
    return true;
  }
  if (load64(block + keepsOffset) == 0) {
    dropBlock(block);
    return false;
  }
  final cell = load64(block + cellBytesOffset),
      end = load64(block + usedEndOffset);
  var free = 0, freeBytes = 0;
  for (var at = block + firstCellOffset; at < end; at += cell) {
    final flags = load32(at + Objects.flagsOffset);
    if (flags & mask != 0) {
      store32(at + Objects.flagsOffset, flags & ~markedFlag);
    } else {
      store64(at, 0);
      store64(at + nextFreeOffset, free);
      free = at;
      freeBytes += cell;
    }
  }
  store64(block + ownFreeOffset, free);
  store64(block + freeBytesOffset, freeBytes);
  store64(block + offeredOffset, 0);
  linkSwept(block);
  return true;
}

/// Keeps a shared [block] where nothing was kept for more cells, or gives back
/// one of another size.
void dropBlock(int block) {
  final bytes = load64(block + blockBytesOffset);
  if (bytes != sharedBlock) return unmapBlock(block, bytes);
  store64(block + nextBlockOffset, load64(heap + emptyOffset));
  store64(heap + emptyOffset, block);
}
