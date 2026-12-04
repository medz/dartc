// A mark-sweep collector that never moves objects.
//
// Objects start with a 32-bit class number and 32-bit flags. They live in
// blocks of equal cells, each size with its own list of free cells; large ones
// have a block each. The sizes are the multiples of 16 up to some size, and
// then four up to each power of two. This file uses only what the compiler
// supports.
import 'cells.dart';
import 'heap_state.dart';
import 'layout.dart';
import 'machine.dart';
import 'program.dart' show afterCollection, outOfMemory;
import 'returns.dart';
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

// Flags of an object. Fixed ones exist from the start of the program. Above
// bit 8 is the size of the cell over 16, or 0 for those with a block each.
const _allocated = 1, _marked = 2, _old = 8, _dirty = 16;

// The state: the blocks, the bytes used up since the last collection and how
// many start the next, the stack of objects to scan, whether any did not fit
// there, the bytes outside that objects stand for, where the queue of collected
// entries is, lists of the marked objects of each weak kind, the bytes of the
// cells marked, lists of free cells, where cells are that were never used, from
// somewhere to the end of a block, lists of blocks not swept since the last
// collection, and the bytes that the free or unused cells were. The last five
// are for each size, of which there are 57. The first stands for those that
// have a block each. Then shared blocks where nothing was kept, which wait for
// more cells until the next collection.
const _blocks = 0, _grown = 8, _limit = 16;
const _pending = 24, _pendingBytes = 32, _pendingEnd = 40;
const _missed = 48, _kept = 96;
const _free = 112, _unused = 568, _unusedEnd = 1024;
const _partial = 1480, _given = 1936;
const _majorBytesLeft = 2408, _forceMajor = 2416, _empty = 2424;
const _stateBytes = 2432;

// A block: the next in its list, the size of its cells, its own size, its
// free cells and their bytes, where cells that were never used begin, and
// whether allocation was offered its cells since it was swept. While that
// tail is offered, its cursor is in the table for the size and the block holds
// the end of its cells.
const _next = 0, _cellBytes = 8, _blockBytes = 16;
const _ownFree = 24, _freeBytes = 32, _usedEnd = 40, _offered = 48;
const _firstCell = 64;

// A free cell holds the next one after its header.
const _nextFree = 8;

const _sharedBlock = 262144, _stressBlock = 16384;
const _smallestLimit = 4194304;
const _firstPendingBytes = 65536, _garbage = 0x5bad5bad5bad5bad;

/// Zeroed memory for an object of [bytes] bytes, marked as in use. Where none
/// is left, it tells [outOfMemory], and gives 0 if that returns.
int allocate(int bytes) {
  final cell = (bytes + 15) & ~15;
  if (cell <= smallCell && heap != 0 && !collectsAlways()) {
    final size = heap + (cell >> 4) * 8, found = load64(size + _free);
    if (found != 0) {
      store64(size + _free, load64(found + _nextFree));
      store64(found, (_allocated | cell << 4) << 32);
      _fill(found + 8, cell - 8, 0);
      return found;
    }
    final unused = load64(size + _unused);
    if (unused != load64(size + _unusedEnd)) {
      store64(size + _unused, unused + cell);
      store64(unused, (_allocated | cell << 4) << 32);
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
  store32(
    found + Objects.flagsOffset,
    _allocated | (cell > largestCell ? 0 : cell << 4),
  );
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
  store64(heap + _pending, pending);
  store64(heap + _pendingBytes, _firstPendingBytes);
  return true;
}

void _fill(int address, int bytes, int value) {
  for (var at = address; at < address + bytes; at += 8) {
    store64(at, value);
  }
}

/// A zeroed cell of a size, or 0 if none is left. Only [bytes] of it are used.
int _take(int size, int cell, int bytes) {
  var unused = load64(size + _unused), end = load64(size + _unusedEnd);
  if (unused == end && load64(size + _free) == 0) {
    _takePartial(size, cell);
    unused = load64(size + _unused);
    end = load64(size + _unusedEnd);
  }
  if (unused != end) {
    store64(size + _unused, unused + cell);
    return unused;
  }
  final found = load64(size + _free);
  if (found == 0) return 0;
  store64(size + _free, load64(found + _nextFree));
  _fill(found, bytes, 0);
  return found;
}

/// Sweeps blocks of this size until one can supply free or unused cells.
/// A block with no surviving cells is given back to the system.
/// New mappings come zeroed.
void _takePartial(int size, int cell) {
  while (true) {
    final block = load64(size + _partial);
    if (block == 0) return;
    store64(size + _partial, load64(block + _next));
    if (!_isSwept(block)) continue;
    final free = load64(block + _ownFree),
        unused = load64(block + _usedEnd),
        end = _cellsEnd(block, load64(block + _blockBytes), cell);
    _give(size, load64(block + _freeBytes) + end - unused);
    if (free == 0 && unused == end) continue;
    store64(block + _offered, 1);
    store64(size + _free, free);
    _offerUnused(block, size, unused, end);
    return;
  }
}

int _cellsEnd(int block, int bytes, int cell) =>
    block + _firstCell + (bytes - _firstCell) ~/ cell * cell;

void _offerUnused(int block, int size, int unused, int end) {
  store64(block + _usedEnd, end);
  store64(size + _unused, unused);
  store64(size + _unusedEnd, end);
}

int _usedCellsEnd(int block, int size) {
  final end = load64(block + _usedEnd);
  return end == load64(size + _unusedEnd) ? load64(size + _unused) : end;
}

/// Puts [block] on the list of those swept.
void _link(int block) {
  store64(block + _next, load64(heap + _blocks));
  store64(heap + _blocks, block);
}

/// Counts what was given before, as that is used up.
void _give(int size, int bytes) {
  store64(heap + _grown, load64(heap + _grown) + load64(size + _given));
  store64(size + _given, bytes);
}

/// Maps more cells of a size, if there is memory for them.
bool _addBlock(int size, int cell) {
  final isLarge = cell > largestCell;
  // Under stress only one cell can be allocated before the next sweep.
  var bytes = isLarge ? cell + _firstCell : _sharedBlock;
  if (collectsAlways() && !isLarge) {
    bytes = cell + _firstCell > _stressBlock ? cell + _firstCell : _stressBlock;
  }
  final block = bytes == _sharedBlock ? _reused() : mapMemory(bytes);
  if (block == 0) return false;
  store64(block + _cellBytes, cell);
  store64(block + _blockBytes, bytes);
  store64(block + _offered, 1);
  _link(block);
  final first = block + _firstCell;
  final end = isLarge ? first + cell : _cellsEnd(block, bytes, cell);
  _offerUnused(block, size, first, end);
  _give(size, end - first);
  // A large one is used up at once.
  if (isLarge) _give(size, 0);
  return true;
}

/// A shared block where nothing was kept, zeroed, or a new one.
int _reused() {
  final block = load64(heap + _empty);
  if (block == 0) return mapMemory(_sharedBlock);
  store64(heap + _empty, load64(block + _next));
  zeroMemory(block + _ownFree, load64(block + _usedEnd) - block - _ownFree);
  return block;
}

/// Gives back the blocks where nothing was kept that no size needed since.
void _releaseEmpty() {
  var block = load64(heap + _empty);
  store64(heap + _empty, 0);
  while (block != 0) {
    final next = load64(block + _next);
    unmapMemory(block, _sharedBlock);
    block = next;
  }
}

/// Maps more cells of a size, after sweeping all blocks to find those where
/// nothing was kept, and then giving those back, if the memory for them is
/// needed. The free cells of the others wait for the next collection.
bool _grow(int size, int cell) {
  if (_addBlock(size, cell)) return true;
  if (_finishSweeping() && _addBlock(size, cell)) return true;
  if (load64(heap + _empty) == 0) return false;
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
  final left = load64(heap + _majorBytesLeft) - load64(heap + _grown);
  store64(heap + _majorBytesLeft, left);
  final wasMinor = load64(heap + sweepMaskOffset) == _marked | _old;
  if (left <= 0 || collectsAlways() && wasMinor) {
    collect();
  } else {
    collectYoung();
  }
}

/// Traces all generations and reclaims unreachable old objects.
void collect() => _collect(false);

/// Traces young objects from roots and from old objects that changed.
void collectYoung() => _collect(heap != 0 && load64(heap + _forceMajor) == 0);

void _collect(bool minor) {
  if (heap == 0) return;
  _releaseEmpty();
  _finishSweeping();
  store64(heap + sweepMaskOffset, minor ? _marked | _old : _marked);
  final remembered = load64(heap + _pending),
      bytes = load64(heap + _pendingEnd);
  for (var at = 0; at < bytes; at += 8) {
    final flags = load64(remembered + at) + Objects.flagsOffset;
    store32(flags, load32(flags) & ~_dirty);
  }
  if (!minor) {
    store64(heap + _pendingEnd, 0);
    store64(heap + _forceMajor, 0);
    store64(heap + queueOffset, 0);
    store64(heap + _kept, 0);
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
  final kept = _sweepLater() + load64(heap + outsideOffset);
  store64(heap + _grown, 0);
  final limit = kept > _smallestLimit ? kept : _smallestLimit;
  store64(heap + _limit, limit);
  if (!minor) store64(heap + _majorBytesLeft, limit * 4);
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
void _markStack() {
  var frame = frameAddress(), native = load64(nativeFrame());
  while (true) {
    final record = findStackMap(stackMaps(), load64(frame + 8) - codeStart());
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

/// Marks what [record] tells of the function with [frame].
void _markFrame(int frame, int record) {
  for (var i = 0, count = slotCount(record); i < count; i++) {
    _mark(load64(frame + slotOffset(record, i) * 8));
  }
}

/// Marks [object], if it is one, to be scanned.
void _mark(int object) {
  // Odd ones are numbers.
  if (object == 0 || object & 1 != 0) return;
  final flags = load32(object + Objects.flagsOffset);
  if (flags & (load64(heap + sweepMaskOffset) | Objects.fixedFlag) != 0) return;
  store32(object + Objects.flagsOffset, flags | _marked | _old);
  store64(heap + _kept, load64(heap + _kept) + (flags >> 8 << 4));
  if (!_push(object)) store64(heap + _missed, 1);
}

/// Remembers an old object whose reference fields have changed.
void remember(int object) {
  final flags = load32(object + Objects.flagsOffset);
  if (flags & (_old | _dirty) != _old) return;
  if (_push(object)) {
    store32(object + Objects.flagsOffset, flags | _dirty);
  } else {
    store64(heap + _forceMajor, 1);
  }
}

bool _push(int object) {
  final end = load64(heap + _pendingEnd);
  if (end == load64(heap + _pendingBytes) && !_growPending()) return false;
  store64(load64(heap + _pending) + end, object);
  store64(heap + _pendingEnd, end + 8);
  return true;
}

bool _growPending() {
  final old = load64(heap + _pending), bytes = load64(heap + _pendingBytes);
  final grown = mapMemory(bytes * 2);
  if (grown == 0) return false;
  for (var at = 0; at < bytes; at += 8) {
    store64(grown + at, load64(old + at));
  }
  unmapMemory(old, bytes);
  store64(heap + _pending, grown);
  store64(heap + _pendingBytes, bytes * 2);
  return true;
}

/// Marks everything that marked objects refer to.
void _scan() {
  while (load64(heap + _pendingEnd) > 0) {
    final end = load64(heap + _pendingEnd) - 8;
    store64(heap + _pendingEnd, end);
    _markFields(load64(load64(heap + _pending) + end));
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
  var block = load64(heap + _blocks);
  while (block != 0) {
    final cell = load64(block + _cellBytes);
    final end = _usedCellsEnd(block, heap + sizeOf(cell) * 8);
    for (var at = block + _firstCell; at < end; at += cell) {
      if (load32(at + Objects.flagsOffset) & _marked != 0) {
        _markFields(at);
        _scan();
      }
    }
    block = load64(block + _next);
  }
}

/// Lets each block be swept when allocation needs it, returning the bytes of
/// the marked cells.
///
/// Blocks with cells of a size move from the list of all to lists of those not
/// swept, from which allocation can take them at once. A block each is swept
/// now, as it has one cell. Where collecting always, freed memory is filled
/// with garbage now.
int _sweepLater() {
  final mask = load64(heap + sweepMaskOffset);
  var link = heap + _blocks, large = 0;
  while (load64(link) != 0) {
    final block = load64(link), cell = load64(block + _cellBytes);
    if (cell <= largestCell) {
      final size = heap + sizeOf(cell) * 8;
      store64(block + _usedEnd, _usedCellsEnd(block, size));
      if (collectsAlways()) _spoil(block);
      store64(link, load64(block + _next));
      store64(block + _next, load64(size + _partial));
      store64(size + _partial, block);
      continue;
    }
    final first = block + _firstCell,
        flags = load32(first + Objects.flagsOffset);
    if (flags & mask != 0) {
      store32(first + Objects.flagsOffset, flags & ~_marked);
      large += cell;
      link = block + _next;
    } else {
      store64(link, load64(block + _next));
      unmapMemory(block, load64(block + _blockBytes));
    }
  }
  // Drop the offered cells once their blocks hold the unused cursors.
  _fill(heap + _free, _partial - _free, 0);
  _fill(heap + _given, drainingOffset - _given, 0);
  return load64(heap + _kept) + large;
}

/// Before marking, sweeps the blocks not swept since the last collection, so
/// that only what this one marks is marked. What was not reachable then never
/// is again, so their free cells stay free. Returns whether a block was given
/// back.
bool _finishSweeping() {
  var isAny = false;
  for (var size = heap; size < heap + _given - _partial; size += 8) {
    while (load64(size + _partial) != 0) {
      final block = load64(size + _partial);
      store64(size + _partial, load64(block + _next));
      if (!_isSwept(block)) isAny = true;
    }
  }
  return isAny;
}

/// Fills the cells of [block] that are not marked with garbage.
void _spoil(int block) {
  final mask = load64(heap + sweepMaskOffset);
  final cell = load64(block + _cellBytes);
  final end = load64(block + _usedEnd);
  for (var at = block + _firstCell; at < end; at += cell) {
    final flags = load32(at + Objects.flagsOffset);
    if (flags & _allocated != 0 && flags & mask == 0) {
      _fill(at, cell, _garbage);
      store64(at, 0);
    }
  }
}

/// Sweeps [block] and puts it on the list of those swept, or gives it back if
/// nothing in it was marked, returning whether it is kept.
bool _isSwept(int block) {
  final mask = load64(heap + sweepMaskOffset);
  // What a sweep keeps is old, and young collections mark nothing old, so a
  // block that allocation did not use since then is as that sweep left it.
  if (mask == _marked | _old && load64(block + _offered) == 0) {
    _link(block);
    return true;
  }
  final cell = load64(block + _cellBytes), end = load64(block + _usedEnd);
  // Nothing is written before a cell that was kept is found.
  var kept = block + _firstCell, free = 0, freeBytes = 0;
  while (kept < end && load32(kept + Objects.flagsOffset) & mask == 0) {
    kept += cell;
  }
  if (kept == end) {
    _drop(block);
    return false;
  }
  for (var at = block + _firstCell; at < end; at += cell) {
    final flags = load32(at + Objects.flagsOffset);
    if (flags & mask != 0) {
      store32(at + Objects.flagsOffset, flags & ~_marked);
    } else {
      store64(at, 0);
      store64(at + _nextFree, free);
      free = at;
      freeBytes += cell;
    }
  }
  store64(block + _ownFree, free);
  store64(block + _freeBytes, freeBytes);
  store64(block + _offered, 0);
  _link(block);
  return true;
}

/// Keeps a shared [block] where nothing was kept for more cells, or gives back
/// one of another size.
void _drop(int block) {
  final bytes = load64(block + _blockBytes);
  if (bytes != _sharedBlock) return unmapMemory(block, bytes);
  store64(block + _next, load64(heap + _empty));
  store64(heap + _empty, block);
}

/// Gives back all the memory of the heap, when its isolate ends. Nothing may be
/// allocated after this.
void releaseHeap() {
  if (heap == 0) return;
  _finishSweeping();
  _releaseEmpty();
  var block = load64(heap + _blocks);
  while (block != 0) {
    final next = load64(block + _next);
    unmapMemory(block, load64(block + _blockBytes));
    block = next;
  }
  unmapMemory(load64(heap + _pending), load64(heap + _pendingBytes));
  unmapMemory(heap, _stateBytes);
  heap = 0;
}
