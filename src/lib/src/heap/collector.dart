// A mark-sweep collector that never moves objects.
//
// Objects start with a 32-bit class number and 32-bit flags. They live in
// blocks of equal cells, whose bitmaps tell which cells are free; large ones
// have a block each. The sizes are the multiples of 16 up to some size, and
// then four up to each power of two. This file uses only what the compiler
// supports.
import 'blocks.dart';
import 'cells.dart';
import 'heap_state.dart';
import 'layout.dart';
import 'machine.dart';
import 'pending.dart';
import 'program.dart' show afterCollection, outOfMemory;
import 'returns.dart';
import 'sweep.dart';
import 'weak.dart';

export 'heap_state.dart' show heap;
export 'weak.dart'
    show
        drainingEntries,
        entryArgument,
        entryFunction,
        entryNext,
        entryValue,
        keepNative,
        nativeEntries;

// The state: the blocks, the bytes used up since the last collection and how
// many start the next, the stack of objects to scan, whether any did not fit
// there, the bytes outside that objects stand for, the bytes in use at which
// the next collection traces everything, where the queue of collected
// entries is, lists of the marked objects of each weak kind, and for each size, of which there are 57: the free cells left
// of a word of the bitmap of cells in use, as set bits, the first cell of that
// word, the next word and the end of the bitmap, lists of blocks with free
// cells, the bytes that the free cells of the last one were, and the zeroed
// cells left of a new block, from somewhere to its end. The first size stands
// for objects that have a block each. Then shared blocks where nothing
// was kept, which wait for more cells until the next collection.
const _grown = 8, _limit = 16;
const _missed = 48;
const _bits = 112, _next = 568, _word = 1024;
const _ready = 1480, _given = 1936;
const _majorKept = 2408, _forceMajor = 2416, _wordEnd = 2432;
const _unused = 2888, _unusedEnd = 3344, _saves = 3800;
const _stateBytes = 3944;

const _stressBlock = 16384;
const _smallestLimit = 4194304;

/// The most bytes allocated between collections. The cost of a young
/// collection follows what survives, not the size of the heap, so the young
/// generation stays this size however large the heap grows.
const _largestLimit = 33554432;
const _firstPendingBytes = 65536;

/// Zeroed memory for an object of [bytes] bytes, marked as in use. Where none
/// is left, it tells [outOfMemory], and gives 0 if that returns.
int allocate(int bytes) {
  final cell = (bytes + 15) & ~15;
  if (cell <= smallCell && heap != 0 && !collectsAlways()) {
    final size = heap + (cell >> 4) * 8;
    final bits = load64(size + _bits);
    if (bits != 0) {
      final at = load64(size + _next) + trailingZeros(bits) * cell;
      store64(size + _bits, bits & bits - 1);
      fillWords(at, bytes, 0);
      return at;
    }
    final unused = load64(size + _unused);
    if (unused != load64(size + _unusedEnd)) {
      store64(size + _unused, unused + cell);
      return unused;
    }
  }
  return _allocateSlowly(cell);
}

int _allocateSlowly(int bytes) {
  final found = _found(bytes);
  if (found == 0) outOfMemory();
  return found;
}

/// A cell for [bytes] bytes, marked as in use, or 0 if no memory is left.
int _found(int bytes) {
  if (heap == 0 && !_start()) return 0;
  if (collectsAlways() || load64(heap + _grown) >= load64(heap + _limit)) {
    _collectOnGrowth();
  }
  final cell = cellFor(bytes), size = heap + sizeOf(cell) * 8;
  var found = _take(size, cell, bytes);
  if (found == 0 && !_grow(size, cell)) {
    collect();
    // A collection may free cells, or the memory for a block.
    found = _take(size, cell, bytes);
    if (found == 0 && !_grow(size, cell)) return 0;
  }
  if (found == 0) found = _take(size, cell, bytes);
  return found;
}

/// Creates the state, if there is memory for it.
bool _start() {
  final state = mapMemory(_stateBytes);
  if (state == 0) return false;
  final pending = mapMemory(_firstPendingBytes);
  if (pending == 0) {
    unmapMemory(state, _stateBytes);
    return false;
  }
  heap = state;
  store64(heap + _limit, _smallestLimit);
  store64(heap + pendingOffset, pending);
  store64(heap + pendingBytesOffset, _firstPendingBytes);
  return true;
}

/// A zeroed cell of a size, or 0 if none is left. Only [bytes] of it are used.
int _take(int size, int cell, int bytes) {
  final unused = load64(size + _unused);
  if (unused != load64(size + _unusedEnd)) {
    store64(size + _unused, unused + cell);
    return unused;
  }
  var bits = load64(size + _bits);
  while (bits == 0) {
    if (!_nextWord(size, cell) && !_takeReady(size)) return 0;
    bits = load64(size + _bits);
  }
  final at = load64(size + _next) + trailingZeros(bits) * cell;
  store64(size + _bits, bits & bits - 1);
  fillWords(at, bytes, 0);
  return at;
}

/// Takes the free cells of the next word of the bitmap that is offered which
/// has any, returning whether there was one.
bool _nextWord(int size, int cell) {
  var word = load64(size + _word);
  final end = load64(size + _wordEnd);
  while (word < end) {
    final block = blockOf(word), index = (word - block - inUseOffset) >> 4;
    var free = ~load64(word);
    final left = load64(block + cellCountOffset) - index * 64;
    if (left < 64) free &= (1 << (left & 63)) - 1;
    word += 16;
    if (free != 0) {
      store64(size + _word, word);
      store64(size + _bits, free);
      store64(size + _next, firstCell(block) + index * 64 * cell);
      return true;
    }
  }
  store64(size + _word, end);
  return false;
}

/// Lets allocation take the free cells of the next block of this size that
/// has any, returning whether there was one.
bool _takeReady(int size) {
  final block = load64(size + _ready);
  if (block == 0) return false;
  store64(size + _ready, load64(block + nextReadyOffset));
  _give(size, load64(block + freeBytesOffset));
  final words = (load64(block + cellCountOffset) + 63) >> 6;
  store64(block + offeredOffset, 1);
  store64(size + _word, block + inUseOffset);
  store64(size + _wordEnd, block + inUseOffset + words * 16);
  return true;
}

/// Counts what was given before, as that is used up.
void _give(int size, int bytes) {
  store64(heap + _grown, load64(heap + _grown) + load64(size + _given));
  store64(size + _given, bytes);
}

/// Maps more cells of a size, if there is memory for them.
bool _addBlock(int size, int cell) {
  final isLarge = cell > largestCell;
  var bytes = sharedBlock;
  // A large object has a block of its own. Under stress only one cell can be
  // allocated before the next sweep.
  if (isLarge || collectsAlways()) {
    // The bitmaps of one cell have a word each.
    final one = cell + marksOffset + 16;
    bytes = one > _stressBlock ? one : _stressBlock;
  }
  final block = bytes == sharedBlock ? _reused() : _reusedLarge(bytes);
  if (block == 0) return false;
  final cells = cellsStart(bytes, cell);
  final count = divide(bytes - cells, cell);
  store64(block + cellsOffset, cells);
  store64(block + cellBytesOffset, cell);
  store64(block + blockBytesOffset, bytes);
  store64(block + reciprocalOffset, divide(1 << 32, cell) + 1);
  store64(block + cellCountOffset, count);
  store64(block + freeBytesOffset, count * cell);
  linkBlock(block);
  // Its cells are zeroed, so allocation need not look at its bitmap.
  store64(block + offeredOffset, 1);
  store64(size + _unused, block + cells);
  store64(size + _unusedEnd, block + cells + count * cell);
  _give(size, count * cell);
  // A large one is used up at once.
  if (isLarge) _give(size, 0);
  return true;
}

/// A zeroed shared block where nothing was kept, or a new one.
///
/// The system's zeroing gets the lines without reading them, which zeroing
/// cells one by one as they are taken cannot.
int _reused() {
  final block = load64(heap + emptyOffset);
  if (block == 0) return mapBlock(sharedBlock);
  store64(heap + emptyOffset, load64(block + nextBlockOffset));
  zeroMemory(block + reciprocalOffset, sharedBlock - reciprocalOffset);
  return block;
}

/// A zeroed block of [bytes] bytes from those of large objects that nothing
/// kept, if one maps as many pages, or a new one.
///
/// It saves the system calls that map and give back memory for each one.
// ponytail: a linear search, of the large blocks that one collection freed.
int _reusedLarge(int bytes) {
  if (bytes > largestReused) return mapBlock(bytes);
  var link = heap + largeOffset;
  while (load64(link) != 0) {
    final block = load64(link);
    final kept = load64(block + blockBytesOffset);
    if (mapsAlike(kept, bytes)) {
      store64(link, load64(block + nextBlockOffset));
      store64(heap + roomOffset, load64(heap + roomOffset) + kept);
      zeroMemory(block + reciprocalOffset, bytes - reciprocalOffset);
      return block;
    }
    link = block + nextBlockOffset;
  }
  return mapBlock(bytes);
}

/// Gives back the blocks where nothing was kept that no size needed since.
void _releaseEmpty() {
  _release(emptyOffset);
  _release(largeOffset);
  // Blocks take more than the bytes of their objects, which the limit counts.
  store64(heap + roomOffset, load64(heap + _limit) * 2);
}

/// Whether blocks wait to be reused, which [releaseWaiting] gives back.
bool get hasWaiting =>
    heap != 0 && load64(heap + emptyOffset) | load64(heap + largeOffset) != 0;

/// Gives back the blocks that wait to be reused, when the isolate is idle.
void releaseWaiting() {
  if (heap != 0) _releaseEmpty();
}

/// Gives back the blocks of the list at [list] in the state.
void _release(int list) {
  var block = load64(heap + list);
  store64(heap + list, 0);
  while (block != 0) {
    final next = load64(block + nextBlockOffset);
    unmapBlock(block, load64(block + blockBytesOffset));
    block = next;
  }
}

/// Maps more cells of a size, after giving back the blocks where nothing was
/// kept if the memory for them is needed.
bool _grow(int size, int cell) {
  if (_addBlock(size, cell)) return true;
  if (load64(heap + emptyOffset) | load64(heap + largeOffset) == 0) {
    return false;
  }
  _releaseEmpty();
  return _addBlock(size, cell);
}

/// Counts [bytes] outside that an object stands for, which can be negative,
/// and collects when more are than the heap may grow by.
void countOutside(int bytes) {
  if (heap == 0 && !_start()) return;
  store64(heap + outsideOffset, load64(heap + outsideOffset) + bytes);
  if (bytes <= 0) return;
  store64(heap + _grown, load64(heap + _grown) + bytes);
  if (load64(heap + _grown) >= load64(heap + _limit)) _collectOnGrowth();
}

void _collectOnGrowth() {
  final wasMinor = load64(heap + sweepMaskOffset) != 0;
  if (collectsAlways() && wasMinor) {
    collect();
  } else {
    collectYoung();
  }
}

/// The state of the generator of identity hashes.
int _hashes = 0;

/// The identity hash of [object], which the upper bits of its flags keep from
/// the first time it is asked for, so that it stays when the object moves.
/// Objects of the image never move, and use where they are.
int identityHash(int object) {
  if (object & 1 != 0) return object >> 4;
  final flags = load32(object + Objects.flagsOffset);
  if (flags & Objects.fixedFlag != 0) return object >> 4;
  if (flags >> 8 != 0) return flags >> 8;
  _hashes = _hashes * 6364136223846793005 + 1442695040888963407;
  final hash = _hashes >> 40 & 0xffffff;
  final kept = hash == 0 ? 1 : hash;
  store32(object + Objects.flagsOffset, flags | kept << 8);
  return kept;
}

/// Traces all generations and reclaims unreachable old objects.
void collect() => _collect(false);

/// Traces young objects from roots and from old objects that changed.
void collectYoung() => _collect(heap != 0 && load64(heap + _forceMajor) == 0);

void _collect(bool minor) {
  if (heap == 0) return;
  _releaseEmpty();
  store64(heap + sweepMaskOffset, minor ? oldFlag : 0);
  final remembered = load64(heap + pendingOffset),
      bytes = load64(heap + pendingEndOffset);
  for (var at = 0; at < bytes; at += 8) {
    final flags = load64(remembered + at) + Objects.flagsOffset;
    store32(flags, load32(flags) & ~dirtyFlag);
  }
  if (!minor) {
    store64(heap + pendingEndOffset, 0);
    store64(heap + _forceMajor, 0);
    store64(heap + queueOffset, 0);
  }
  _markStack();
  final roots = globalRoots(), count = globalRootCount();
  for (var i = 0; i < count; i++) {
    _mark(load64(roots + i * 8));
  }
  _markNativeList(nativesOffset, minor);
  _markNativeList(drainingOffset, minor);
  _scanAll();
  while (_markValues()) {
    _scanAll();
  }
  clearReferences();
  clearProperties();
  clearEntries();
  final kept = _sweep() + load64(heap + outsideOffset);
  store64(heap + _grown, 0);
  final grown = kept > _smallestLimit ? kept : _smallestLimit;
  store64(heap + _limit, grown < _largestLimit ? grown : _largestLimit);
  // Old objects may double before they are traced again, so tracing them
  // costs at most once more for each byte that young collections kept.
  if (!minor) {
    store64(heap + _majorKept, kept + grown);
  } else if (kept >= load64(heap + _majorKept)) {
    store64(heap + _forceMajor, 1);
  }
  afterCollection();
}

// Native finalization also relinks entries by raw address during callbacks.
void _markNativeList(int slot, bool minor) {
  var entry = load64(heap + slot);
  if (!minor) return _mark(entry);
  while (entry != 0) {
    _mark(entry);
    entry = load64(entryNext(entry));
  }
}

void _scanAll() {
  _scan();
  while (load64(heap + _missed) != 0) {
    store64(heap + _missed, 0);
    _scanMarked();
  }
}

/// Marks what the functions that are running refer to.
///
/// It notes where each preserved register of the function it comes to was
/// saved: this function saves all of them, and each function those that it
/// changes, for the one that called it.
void _markStack() {
  var frame = frameAddress(), native = load64(nativeFrame());
  final maps = stackMaps(), count = preservedCount(maps);
  for (var i = 0; i < count; i++) {
    store64(heap + _saves + i * 8, frame - (count - i) * 8);
  }
  while (true) {
    final record = findStackMap(maps, load64(frame + 8) - codeStart());
    if (record == 0) {
      // C called this. What called C is further out, if there is anything.
      if (native == 0) return;
      frame = native;
      native = load64(native - 8);
      continue;
    }
    // The record tells about the caller, whose frame is stored first.
    frame = load64(frame);
    _markFrame(frame, record);
  }
}

/// Marks what [record] tells of the function with [frame], and notes where
/// it saved the registers of the function that called it.
void _markFrame(int frame, int record) {
  for (var i = 0, count = slotCount(record); i < count; i++) {
    _mark(load64(frame + slotOffset(record, i) * 8));
  }
  var registers = registerMask(record), saved = savedMask(record), at = frame;
  for (var bits = saved; bits != 0; bits >>= 1) {
    at -= (bits & 1) * 8;
  }
  for (var slot = heap + _saves; registers | saved != 0; slot += 8) {
    if (registers & 1 != 0) _mark(load64(load64(slot)));
    if (saved & 1 != 0) {
      store64(slot, at);
      at += 8;
    }
    registers >>= 1;
    saved >>= 1;
  }
}

/// Marks [object], if it is one, to be scanned.
void _mark(int object) {
  // Odd ones are numbers.
  if (object == 0 || object & 1 != 0) return;
  final flags = load32(object + Objects.flagsOffset);
  if (flags & (load64(heap + sweepMaskOffset) | Objects.fixedFlag) != 0) return;
  final block = blockOf(object), index = cellIndex(block, object);
  final word = block + marksOffset + (index >> 6) * 16, bits = load64(word);
  final bit = 1 << (index & 63);
  if (bits & bit != 0) return;
  store64(word, bits | bit);
  store64(block + markedOffset, load64(block + markedOffset) + 1);
  store32(object + Objects.flagsOffset, flags | oldFlag);
  // Pushes without a call while there is room.
  final end = load64(heap + pendingEndOffset);
  if (end == load64(heap + pendingBytesOffset)) return _markGrowing(object);
  store64(load64(heap + pendingOffset) + end, object);
  store64(heap + pendingEndOffset, end + 8);
}

void _markGrowing(int object) {
  if (!pushPending(object)) store64(heap + _missed, 1);
}

/// Remembers an old object whose reference fields have changed.
void remember(int object) {
  final flags = load32(object + Objects.flagsOffset);
  if (flags & (oldFlag | dirtyFlag) != oldFlag) return;
  if (pushPending(object)) {
    store32(object + Objects.flagsOffset, flags | dirtyFlag);
  } else {
    store64(heap + _forceMajor, 1);
  }
}

/// Marks everything that marked objects refer to.
void _scan() {
  while (load64(heap + pendingEndOffset) > 0) {
    final end = load64(heap + pendingEndOffset) - 8;
    store64(heap + pendingEndOffset, end);
    _markFields(load64(load64(heap + pendingOffset) + end));
  }
}

void _markFields(int object) {
  final table = classTable();
  final record = table + load32(table + load32(object) * 4);
  final count = load32(record);
  for (var i = 0; i < count; i++) {
    _mark(load64(object + load32(record + ClassRecord.offsets + i * 4)));
  }
  final kind = load32(record + ClassRecord.kind) & ClassKinds.kindBits;
  if (kind == 0) return;
  if (kind != ClassKinds.arrays) return noteWeak(object, record, kind);
  final length = load64(object + Objects.lengthOffset);
  for (var i = 0; i < length; i++) {
    _mark(load64(object + Objects.elementsOffset + i * 8));
  }
}

/// Marks the values of the properties whose keys are alive. Returns whether
/// there were any.
bool _markValues() {
  var isAny = false, before = propertiesHead();
  var property = load64(before);
  while (property > 1) {
    final link = property + weakField(property, 2), next = load64(link);
    if (isAlive(load64(property + weakField(property, 0)))) {
      isAny = true;
      store64(before, next);
      store64(link, 0);
      _mark(load64(property + weakField(property, 1)));
    } else {
      before = link;
    }
    property = next;
  }
  return isAny;
}

/// Marks everything that any marked object refers to.
void _scanMarked() {
  var block = load64(heap + blocksOffset);
  while (block != 0) {
    final cell = load64(block + cellBytesOffset);
    for (var i = 0, count = load64(block + cellCountOffset); i < count; i++) {
      if (hasBit(block + marksOffset, i)) {
        _markFields(firstCell(block) + i * cell);
        _scan();
      }
    }
    block = load64(block + nextBlockOffset);
  }
}

/// Sweeps every block, giving back those where nothing was kept and putting
/// those with free cells on the lists of their sizes. Returns the bytes kept.
int _sweep() {
  fillWords(heap + _bits, _given - _bits, 0);
  fillWords(heap + _wordEnd, largeOffset - _wordEnd, 0);
  fillWords(heap + _given, drainingOffset - _given, 0);
  var link = heap + blocksOffset, kept = 0;
  while (load64(link) != 0) {
    final block = load64(link), cell = load64(block + cellBytesOffset);
    final bytes = load64(block + cellCountOffset) * cell;
    final free = sweptBytes(block);
    if (free == bytes) {
      store64(link, load64(block + nextBlockOffset));
      dropBlock(block);
      continue;
    }
    kept += bytes - free;
    // A large object has no free cells.
    if (free != 0) {
      final size = heap + sizeOf(cell) * 8;
      store64(block + nextReadyOffset, load64(size + _ready));
      store64(size + _ready, block);
    }
    link = block + nextBlockOffset;
  }
  return kept;
}

/// Gives back all the memory of the heap, when its isolate ends. Nothing may be
/// allocated after this.
void releaseHeap() {
  if (heap == 0) return;
  _releaseEmpty();
  var block = load64(heap + blocksOffset);
  while (block != 0) {
    final next = load64(block + nextBlockOffset);
    unmapBlock(block, load64(block + blockBytesOffset));
    block = next;
  }
  unmapMemory(load64(heap + pendingOffset), load64(heap + pendingBytesOffset));
  unmapMemory(heap, _stateBytes);
  heap = 0;
}
