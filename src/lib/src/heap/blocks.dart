// Blocks of cells start at multiples of [sharedBlock], the size of the blocks
// that cells of a size share, so the block of an object is its address without
// the lower bits. Marking finds it there to note that the block keeps a cell.
import 'machine.dart';

const sharedBlock = 262144;

// A block: the next in its list, the size of its cells, its own size, its
// free cells and their bytes, where cells that were never used begin, and
// whether allocation was offered its cells since it was swept. While that
// tail is offered, its cursor is in the table for the size and the block holds
// the end of its cells. Then whether it may hold a cell that its sweep keeps.
const nextBlockOffset = 0, cellBytesOffset = 8, blockBytesOffset = 16;
const ownFreeOffset = 24, freeBytesOffset = 32, usedEndOffset = 40;
const offeredOffset = 48, keepsOffset = 56, firstCellOffset = 64;

// A free cell holds the next one after its header.
const nextFreeOffset = 8;

// Flags of an object. Fixed ones exist from the start of the program. Above
// bit 8 is the size of the cell over 16, or 0 for those with a block each.
const allocatedFlag = 1, markedFlag = 2, oldFlag = 8, dirtyFlag = 16;

/// The bytes that pages of the system come in, or a multiple of them.
const _page = 16384;

/// The block that [object] is in.
int blockOf(int object) => object & -sharedBlock;

/// A zeroed block of [bytes] bytes, or 0 if there is no memory for it.
///
/// It maps more than it needs and gives back what is around the aligned part.
int mapBlock(int bytes) {
  final kept = _mapped(bytes), found = mapMemory(kept + sharedBlock);
  if (found == 0) return 0;
  final block = (found + sharedBlock - 1) & -sharedBlock;
  if (block != found) unmapMemory(found, block - found);
  unmapMemory(block + kept, found + sharedBlock - block);
  return block;
}

/// Gives back [block] of [bytes] bytes.
void unmapBlock(int block, int bytes) => unmapMemory(block, _mapped(bytes));

int _mapped(int bytes) => (bytes + _page - 1) & -_page;
