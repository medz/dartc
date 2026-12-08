// Blocks of cells start at multiples of [sharedBlock], the size of the blocks
// that cells of a size share, so the block of an object is its address without
// the lower bits. Marking finds it there to note that the block keeps a cell.
import 'machine.dart';

const sharedBlock = 262144;

/// The largest block of a large object that waits to be reused. Larger ones
/// are given back, as new memory from the system needs no zeroing.
const largestReused = 1024 * 1024;

// A block: the next in its list, the size of its cells, its own size, what
// multiplies the distance of a cell from the first to give its index, how
// many cells it has and the bytes of those that were free when it was swept.
// Then whether allocation was offered its cells since it was swept, the next
// block of its size with free cells, where its cells are and how many of them
// the collection marked. Before its cells it has two bitmaps, whose words
// alternate: a bit for each cell that marking reached, and one for each cell
// that was in use when the block was swept. A large object has a block with
// one cell.
const nextBlockOffset = 0, cellBytesOffset = 8, blockBytesOffset = 16;
const reciprocalOffset = 24, cellCountOffset = 32, freeBytesOffset = 40;
const offeredOffset = 48, nextReadyOffset = 56, cellsOffset = 64;
const markedOffset = 72;
const marksOffset = 80, inUseOffset = 88;

// Flags of an object. Fixed ones exist from the start of the program. Above
// bit 8 is the size of the cell over 16, or 0 for those with a block each.
const oldFlag = 8, dirtyFlag = 16;

/// The bytes that pages of the system come in, or a multiple of them.
const _page = 16384;

/// The block that [object] is in.
int blockOf(int object) => object & -sharedBlock;

/// Where the cells of a block of [bytes] bytes start, if they have
/// [cell] bytes: after the bitmaps, with a bit for each cell that could fit.
int cellsStart(int bytes, int cell) =>
    marksOffset + ((divide(bytes - marksOffset, cell) + 63) >> 6) * 16;

/// The first cell of [block].
int firstCell(int block) => block + load64(block + cellsOffset);

/// Which cell of [block] [object] is.
int cellIndex(int block, int object) =>
    (object - firstCell(block)) * load64(block + reciprocalOffset) >>> 32;

/// Whether the bit of cell [index] is set in the bitmap at [bitmap].
bool hasBit(int bitmap, int index) =>
    load64(bitmap + (index >> 6) * 16) & 1 << (index & 63) != 0;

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

/// Whether blocks of [bytes] and of [other] bytes map as many pages.
bool mapsAlike(int bytes, int other) => _mapped(bytes) == _mapped(other);

int _mapped(int bytes) => (bytes + _page - 1) & -_page;
