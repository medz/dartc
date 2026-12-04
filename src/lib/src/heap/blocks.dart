// Blocks of cells start at multiples of [sharedBlock], the size of the blocks
// that cells of a size share, so the block of an object is its address without
// the lower bits. Marking finds it there to note that the block keeps a cell.
import 'machine.dart';

const sharedBlock = 262144;

/// Where a block tells whether it may hold a cell that its sweep keeps.
const keepsOffset = 56;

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
