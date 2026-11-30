// A mark-sweep collector that never moves objects.
//
// Objects start with a 32-bit class number and 32-bit flags. They live in
// blocks of equal cells, each size with its own list of free cells; large ones
// have a block each. The sizes are the multiples of 16 up to some size, and
// then four up to each power of two. This file uses only what the compiler
// supports.
import 'machine.dart';
import 'program.dart' show afterCollection, outOfMemory;
import 'returns.dart';

/// Where the collector's own state is, or 0 before the first allocation.
int heap = 0;

// Flags of an object. Fixed ones exist from the start of the program. Above
// bit 8 is the size of the cell over 16, or 0 for those with a block each.
const _flags = 4, _allocated = 1, _marked = 2, _fixed = 4;

// The state: the blocks, the bytes used up since the last collection and how
// many start the next, the stack of objects to scan, whether any did not fit
// there, the bytes outside that objects stand for, where the queue of collected
// entries is, lists of the marked objects of each weak kind, the bytes of the
// cells marked, lists of free cells, where cells are that were never used, from
// somewhere to the end of a block, lists of blocks not swept since the last
// collection, and the bytes that the free or unused cells were. The last five
// are for each size, of which there are 57. The first stands for those that
// have a block each.
const _blocks = 0, _grown = 8, _limit = 16;
const _pending = 24, _pendingBytes = 32, _pendingEnd = 40;
const _missed = 48, _outside = 56, _queue = 64, _weak = 56, _kept = 96;
const _natives = 104;
const _free = 112, _unused = 568, _unusedEnd = 1024;
const _partial = 1480, _given = 1936, _draining = 2392, _stateBytes = 2400;

// Kinds of classes, in their records. What is weak is told by the offsets after
// those of other references. References have a target and a link; properties a
// key, its value and a link; entries a value, what detaches them, a finalizer,
// the function of C and what it takes, bytes outside and a link. The queue has
// only the first entry.
const _arrays = 1, _references = 2, _properties = 3, _entries = 4, _queues = 5;

/// The bits of the kind in its word, above which there is more about the class.
const _kindBits = 127;

// A block: the next one swept, the size of its cells, its own size, its free
// cells and their bytes, as long as they are not taken, and the next block of
// the size not swept.
const _next = 0, _cellBytes = 8, _blockBytes = 16;
const _ownFree = 24, _freeBytes = 32, _nextPartial = 40, _firstCell = 48;

// Where arrays have their number of elements, and where those are.
const _length = 16, _elements = 24;

// A free cell holds the next one after its header.
const _nextFree = 8;

const _sharedBlock = 262144, _smallCell = 512, _largestCell = 32768;
const _smallestLimit = 4194304;
const _firstPendingBytes = 65536, _garbage = 0x5bad5bad5bad5bad;

/// Zeroed memory for an object of [bytes] bytes, marked as in use. Where none
/// is left, it tells [outOfMemory], and gives 0 if that returns.
int allocate(int bytes) {
  final cell = (bytes + 15) & ~15;
  if (cell <= _smallCell && heap != 0 && !collectsAlways()) {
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
    collect();
  }
  final cell = _cellFor(bytes), size = heap + _sizeOf(cell) * 8;
  var found = _take(size, cell, bytes);
  if (found == 0 && !_grow(size, cell)) {
    collect();
    // A collection may free cells, or the memory for a block.
    found = _take(size, cell, bytes);
    if (found == 0 && !_grow(size, cell)) return 0;
  }
  if (found == 0) found = _take(size, cell, bytes);
  store32(found + _flags, _allocated | (cell > _largestCell ? 0 : cell << 4));
  return found;
}

/// The size of the cell that [bytes] need, which are a multiple of 16.
int _cellFor(int bytes) {
  if (bytes <= _smallCell || bytes > _largestCell) return bytes;
  var step = _smallCell ~/ 4;
  while (bytes > step * 8) {
    step *= 2;
  }
  return (bytes + step - 1) & -step;
}

/// Which of the sizes [cell] is. The large ones are one.
int _sizeOf(int cell) {
  if (cell <= _smallCell) return cell >> 4;
  if (cell > _largestCell) return 0;
  var shift = 7, first = _smallCell ~/ 16;
  while (cell >> shift > 8) {
    shift++;
    first += 4;
  }
  return first + (cell >> shift) - 4;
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
  final unused = load64(size + _unused);
  if (unused != load64(size + _unusedEnd)) {
    store64(size + _unused, unused + cell);
    return unused;
  }
  if (load64(size + _free) == 0) _takePartial(size);
  final found = load64(size + _free);
  if (found == 0) return 0;
  store64(size + _free, load64(found + _nextFree));
  _fill(found, bytes, 0);
  return found;
}

/// Sweeps blocks not swept since the last collection until one has free cells,
/// and takes them, after all others of the size were used. A block where
/// nothing was marked is given back, as new memory comes zeroed.
void _takePartial(int size) {
  while (load64(size + _free) == 0) {
    final block = load64(size + _partial);
    if (block == 0) return;
    store64(size + _partial, load64(block + _nextPartial));
    if (!_isSwept(block)) continue;
    store64(size + _free, load64(block + _ownFree));
    _give(size, load64(block + _freeBytes));
  }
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
  final isLarge = cell > _largestCell;
  final bytes = isLarge ? cell + _firstCell : _sharedBlock;
  final block = mapMemory(bytes);
  if (block == 0) return false;
  store64(block + _cellBytes, cell);
  store64(block + _blockBytes, bytes);
  _link(block);
  final first = block + _firstCell;
  final cells = isLarge ? cell : (bytes - _firstCell) ~/ cell * cell;
  store64(size + _unused, first);
  store64(size + _unusedEnd, first + cells);
  _give(size, cells);
  // A large one is used up at once.
  if (isLarge) _give(size, 0);
  return true;
}

/// Maps more cells of a size, after sweeping all blocks to give back those
/// where nothing was kept, if the memory for them is needed. The free cells of
/// the others wait for the next collection.
bool _grow(int size, int cell) =>
    _addBlock(size, cell) || _finishSweeping() && _addBlock(size, cell);

/// Counts [bytes] outside that an object stands for, which can be negative,
/// and collects when more are than the heap may grow by.
void countOutside(int bytes) {
  if (heap == 0 && !_start()) return;
  store64(heap + _outside, load64(heap + _outside) + bytes);
  if (bytes <= 0) return;
  store64(heap + _grown, load64(heap + _grown) + bytes);
  if (load64(heap + _grown) >= load64(heap + _limit)) collect();
}

/// Frees every object that the program cannot reach.
void collect() {
  if (heap == 0) return;
  _finishSweeping();
  store64(heap + _queue, 0);
  store64(heap + _kept, 0);
  _markStack();
  final roots = globalRoots(), count = globalRootCount();
  for (var i = 0; i < count; i++) {
    _mark(load64(roots + i * 8));
  }
  _mark(load64(heap + _natives));
  _mark(load64(heap + _draining));
  _scanAll();
  while (_markValues()) {
    _scanAll();
  }
  _clearReferences();
  _clearProperties();
  _clearEntries();
  final kept = _sweepLater() + load64(heap + _outside);
  store64(heap + _grown, 0);
  store64(heap + _limit, kept > _smallestLimit ? kept : _smallestLimit);
  afterCollection();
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
  final first = load32(record), count = first & 0x7fff;
  if (first & 0x8000 != 0) {
    for (var i = 1; i <= count; i++) {
      _mark(load64(frame + load32Signed(record + i * 4) * 8));
    }
    return;
  }
  for (var i = 1; i <= count; i++) {
    final word = load32Signed(record + (i >> 1) * 4);
    // The lower half keeps its sign where it is moved up and down.
    final offset = i & 1 != 0 ? word >> 16 : word << 48 >> 48;
    _mark(load64(frame + offset * 8));
  }
}

/// Marks [object], if it is one, to be scanned.
void _mark(int object) {
  // Odd ones are numbers.
  if (object == 0 || object & 1 != 0) return;
  final flags = load32(object + _flags);
  if (flags & (_marked | _fixed) != 0) return;
  store32(object + _flags, flags | _marked);
  store64(heap + _kept, load64(heap + _kept) + (flags >> 8 << 4));
  final end = load64(heap + _pendingEnd);
  if (end == load64(heap + _pendingBytes) && !_growPending()) {
    // Scanning what is marked again finds it.
    store64(heap + _missed, 1);
    return;
  }
  store64(load64(heap + _pending) + end, object);
  store64(heap + _pendingEnd, end + 8);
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
    _mark(load64(object + load32(record + 8 + i * 4)));
  }
  final kind = load32(record + 4) & _kindBits;
  if (kind == 0) return;
  if (kind != _arrays) return _noteWeak(object, record, kind);
  final length = load64(object + _length);
  for (var i = 0; i < length; i++) {
    _mark(load64(object + _elements + i * 8));
  }
}

/// Notes the marked [object], which is of a weak [kind].
void _noteWeak(int object, int record, int kind) {
  if (kind == _queues) {
    store64(heap + _queue, object + load32(record + 8));
    return;
  }
  final link = object + _offsetOf(object, kind == _entries ? 6 : kind - 1);
  // It can be scanned again.
  if (load64(link) != 0) return;
  final list = heap + _weak + kind * 8, first = load64(list);
  store64(link, first == 0 ? 1 : first);
  store64(list, object);
}

/// Where the weak [object] has a field, of which [index] tells the place among
/// those that are not marked.
int _offsetOf(int object, int index) {
  final table = classTable();
  final record = table + load32(table + load32(object) * 4);
  return load32(record + 8 + (load32(record) + index) * 4);
}

/// What was noted before the object that has [link], or 0.
int _unlink(int link) {
  final next = load64(link);
  store64(link, 0);
  return next == 1 ? 0 : next;
}

bool _isAlive(int object) =>
    object == 0 ||
    object & 1 != 0 ||
    load32(object + _flags) & (_marked | _fixed) != 0;

/// Marks the values of the properties whose keys are alive. Returns whether
/// there were any.
bool _markValues() {
  var isAny = false, before = heap + _weak + _properties * 8;
  var property = load64(before);
  while (property > 1) {
    final link = property + _offsetOf(property, 2), next = load64(link);
    if (_isAlive(load64(property + _offsetOf(property, 0)))) {
      isAny = true;
      store64(before, next);
      store64(link, 0);
      _mark(load64(property + _offsetOf(property, 1)));
    } else {
      before = link;
    }
    property = next;
  }
  return isAny;
}

/// The objects of [kind] that are noted, which are no longer.
int _takeWeak(int kind) {
  final list = heap + _weak + kind * 8, first = load64(list);
  store64(list, 0);
  return first == 1 ? 0 : first;
}

void _clearReferences() {
  var reference = _takeWeak(_references);
  while (reference != 0) {
    final target = reference + _offsetOf(reference, 0);
    if (!_isAlive(load64(target))) store64(target, 0);
    reference = _unlink(reference + _offsetOf(reference, 1));
  }
}

/// Clears the properties that are left, as their keys are not alive.
void _clearProperties() {
  var property = _takeWeak(_properties);
  while (property != 0) {
    store64(property + _offsetOf(property, 0), 0);
    store64(property + _offsetOf(property, 1), 0);
    property = _unlink(property + _offsetOf(property, 2));
  }
}

/// Puts the entries of finalizers whose values are not alive into the queue.
void _clearEntries() {
  var entry = _takeWeak(_entries);
  while (entry != 0) {
    for (var i = 1; i <= 2; i++) {
      final field = entry + _offsetOf(entry, i);
      if (!_isAlive(load64(field))) store64(field, 0);
    }
    final value = entry + _offsetOf(entry, 0);
    if (!_isAlive(load64(value))) {
      store64(value, 0);
      final bytes = entry + _offsetOf(entry, 5);
      store64(heap + _outside, load64(heap + _outside) - load64(bytes));
      store64(bytes, 0);
      final queue = load64(heap + _queue);
      if (queue != 0 && load64(entry + _offsetOf(entry, 2)) != 0) {
        store64(entryNext(entry), load64(queue));
        store64(queue, entry);
      }
    }
    entry = _unlink(entry + _offsetOf(entry, 6));
  }
}

/// Keeps the [entry] that has a function of C and no finalizer, until
/// [nativeEntries] no longer has it.
void keepNative(int entry) {
  store64(entryNext(entry), load64(heap + _natives));
  store64(heap + _natives, entry);
}

/// Where the first entry whose function of C is about to be called is, which
/// is kept until then; each has the next.
int drainingEntries() => heap + _draining;

/// Where the first entry kept for its function of C is; each has the next.
int nativeEntries() => heap + _natives;

/// Where [entry] has the next one, in the queue or among those that are kept.
/// The second of its other references is that.
int entryNext(int entry) {
  final table = classTable();
  final record = table + load32(table + load32(entry) * 4);
  return entry + load32(record + 12);
}

/// Where [entry] has its value, which is 0 once that is gone.
int entryValue(int entry) => entry + _offsetOf(entry, 0);

/// Where [entry] has the function of C to call.
int entryFunction(int entry) => entry + _offsetOf(entry, 3);

/// Where [entry] has what that takes.
int entryArgument(int entry) => entry + _offsetOf(entry, 4);

/// Marks everything that any marked object refers to.
void _scanMarked() {
  var block = load64(heap + _blocks);
  while (block != 0) {
    final cell = load64(block + _cellBytes);
    final end = block + load64(block + _blockBytes);
    for (var at = block + _firstCell; at + cell <= end; at += cell) {
      if (load32(at + _flags) & _marked != 0) {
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
  // The tables of each size, but not the entries being drained, which go on.
  _fill(heap + _free, _draining - _free, 0);
  var link = heap + _blocks, large = 0;
  while (load64(link) != 0) {
    final block = load64(link), cell = load64(block + _cellBytes);
    final first = block + _firstCell, flags = load32(first + _flags);
    if (cell <= _largestCell) {
      if (collectsAlways()) _spoil(block);
      final size = heap + _sizeOf(cell) * 8;
      store64(link, load64(block + _next));
      store64(block + _nextPartial, load64(size + _partial));
      store64(size + _partial, block);
    } else if (flags & _marked != 0) {
      store32(first + _flags, flags ^ _marked);
      large += cell;
      link = block + _next;
    } else {
      store64(link, load64(block + _next));
      unmapMemory(block, load64(block + _blockBytes));
    }
  }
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
      store64(size + _partial, load64(block + _nextPartial));
      if (!_isSwept(block)) isAny = true;
    }
  }
  return isAny;
}

/// Fills the cells of [block] that are not marked with garbage.
void _spoil(int block) {
  final cell = load64(block + _cellBytes);
  final end = block + load64(block + _blockBytes);
  for (var at = block + _firstCell; at + cell <= end; at += cell) {
    if (load32(at + _flags) & _marked == 0) {
      _fill(at, cell, _garbage);
      store64(at, 0);
    }
  }
}

/// Sweeps [block] and puts it on the list of those swept, or gives it back if
/// nothing in it was marked, returning whether it is kept.
bool _isSwept(int block) {
  final cell = load64(block + _cellBytes);
  final end = block + load64(block + _blockBytes);
  var free = 0, freeBytes = 0, isUsed = false;
  for (var at = block + _firstCell; at + cell <= end; at += cell) {
    final flags = load32(at + _flags);
    if (flags & _marked != 0) {
      store32(at + _flags, flags ^ _marked);
      isUsed = true;
    } else {
      store64(at, 0);
      store64(at + _nextFree, free);
      free = at;
      freeBytes += cell;
    }
  }
  if (!isUsed) {
    unmapMemory(block, end - block);
    return false;
  }
  store64(block + _ownFree, free);
  store64(block + _freeBytes, freeBytes);
  _link(block);
  return true;
}

/// Gives back all the memory of the heap, when its isolate ends. Nothing may be
/// allocated after this.
void releaseHeap() {
  if (heap == 0) return;
  _finishSweeping();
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
