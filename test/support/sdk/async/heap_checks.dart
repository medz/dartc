// Linked into dart:async only when building the native heap validation program.
import 'dart:_heap/blocks.dart' as block;
import 'dart:_heap/collector.dart' as gc;
import 'dart:_heap/heap_state.dart' as state;
import 'dart:_heap/layout.dart' show Objects;
import 'dart:_heap/machine.dart' as mem;
import 'dart:_heap/pending.dart' as pending;

int _nowForHeap = 1;
int steadyTime() => _nowForHeap;

Never _badHeap(String reason, int address) =>
    throw StateError('$reason at ${address.toRadixString(16)}');

int _head(int slot) => mem.load64(state.heap + slot);
int _nextBlock(int at) => at == 0 ? 0 : mem.load64(at + block.nextBlockOffset);

void _acyclic(int head) {
  var slow = head, fast = head;
  while (fast != 0) {
    slow = _nextBlock(slow);
    fast = _nextBlock(_nextBlock(fast));
    if (fast != 0 && slow == fast) _badHeap('cycle', fast);
  }
}

bool _containsBlock(int head, int wanted) {
  for (var at = head; at != 0; at = _nextBlock(at)) {
    if (at == wanted) return true;
  }
  return false;
}

void _checkSweep(int budget) {
  final active = _head(state.blocksOffset);
  final empty = _head(state.emptyOffset), large = _head(state.largeOffset);
  _acyclic(active);
  _acyclic(empty);
  _acyclic(large);
  var waitingBytes = 0;
  for (var at = large; at != 0; at = _nextBlock(at)) {
    final bytes = mem.load64(at + block.blockBytesOffset);
    if (bytes > block.largestReused ||
        bytes == block.sharedBlock ||
        _containsBlock(empty, at))
      _badHeap('invalid waiting block', at);
    waitingBytes += bytes;
  }
  for (var at = empty; at != 0; at = _nextBlock(at)) {
    if (mem.load64(at + block.blockBytesOffset) != block.sharedBlock) {
      _badHeap('invalid shared block', at);
    }
  }
  final room = _head(state.roomOffset);
  if (room < 0 || room + waitingBytes != budget)
    _badHeap('reuse budget', large);
  for (var at = active; at != 0; at = _nextBlock(at)) {
    if (_containsBlock(empty, at) || _containsBlock(large, at)) {
      _badHeap('active block on waiting list', at);
    }
    final count = mem.load64(at + block.cellCountOffset);
    var used = 0;
    for (var i = 0; i < count; i++) {
      if (block.hasBit(at + block.inUseOffset, i)) used++;
      if (block.hasBit(at + block.marksOffset, i))
        _badHeap('uncleared mark', at);
    }
    final free = (count - used) * mem.load64(at + block.cellBytesOffset);
    if (free != mem.load64(at + block.freeBytesOffset))
      _badHeap('free bytes', at);
  }
}

class _HeapParent {
  _HeapChild? child;
}

class _HeapChild {
  int value = 41;
}

final _heapParent = _HeapParent();

void _setYoungChild() {
  _heapParent.child = _HeapChild();
}

void _checkRemembered() {
  final parent = mem.addressOf(_heapParent);
  _setYoungChild();
  final flags = mem.load32(parent + Objects.flagsOffset);
  if ((flags & (block.oldFlag | block.dirtyFlag)) !=
      (block.oldFlag | block.dirtyFlag)) {
    _badHeap('unremembered parent', parent);
  }
  final list = _head(pending.pendingOffset),
      end = _head(pending.pendingEndOffset);
  var found = false;
  for (var i = 0; i < end; i += 8) {
    if (mem.load64(list + i) == parent) found = true;
  }
  if (!found) _badHeap('missing remembered entry', parent);
  gc.collectYoung();
  if (_head(state.sweepMaskOffset) != block.oldFlag)
    _badHeap('expected young collection', parent);
  final child = _heapParent.child!,
      raw = mem.addressOf(child),
      at = block.blockOf(raw);
  if (!_containsBlock(_head(state.blocksOffset), at) ||
      !block.hasBit(at + block.inUseOffset, block.cellIndex(at, raw)) ||
      child.value != 41)
    _badHeap('lost young child', parent);
}

void checkHeapReuse() {
  _heapParent.child = null;
  gc.collect();
  _checkRemembered();
  gc.releaseWaiting();
  final budget = _head(state.roomOffset);
  const bytes = 65536;
  // Put a different page count ahead of the reusable block in the waiting list.
  final other = block.blockOf(gc.allocate(98304));
  final first = gc.allocate(bytes), original = block.blockOf(first);
  mem.store64(first + 256, 41);
  gc.allocate(block.largestReused); // Its block header puts it over the limit.
  gc.collect();
  _checkSweep(budget);
  final waiting = _head(state.largeOffset);
  if (!_containsBlock(waiting, original) || !_containsBlock(waiting, other)) {
    _badHeap('large block did not wait', original);
  }
  final raw = gc.allocate(bytes - 16), reused = block.blockOf(raw);
  if (reused != original) _badHeap('same-page block not reused', reused);
  if (!_containsBlock(_head(state.blocksOffset), reused) ||
      _containsBlock(_head(state.largeOffset), reused))
    _badHeap('unregistered reuse', reused);
  for (var i = 0; i < bytes - 16; i += 8) {
    if (mem.load64(raw + i) != 0) _badHeap('nonzero reused cell', raw + i);
  }
  gc.collect();
  _checkSweep(budget);
  if (_containsBlock(_head(state.largeOffset), other))
    _badHeap('kept across collections', other);
  if (!_containsBlock(_head(state.largeOffset), reused))
    _badHeap('lost waiting block', reused);
  _wait(0);
  _nowForHeap += 999999000;
  _wait(0);
  if (!gc.hasWaiting) _badHeap('early idle release', reused);
  _nowForHeap += 1000;
  _wait(0);
  if (gc.hasWaiting || _head(state.roomOffset) != budget)
    _badHeap('missed idle release', reused);
}
