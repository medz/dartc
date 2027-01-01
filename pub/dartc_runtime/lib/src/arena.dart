part of '../dartc_runtime.dart';

/// Both the first collection and later ones operate on one reservation.
/// A program without live roots can take its entire grant on the miss
/// edge itself. No call or frame walk is needed to reclaim the old grant.
final class _Arena(
  final WordBuilder f,
  WordBlock entry,
  final PageServices pages,
  final int mapped, {
  required bool handsOn,
}) {
  final first = f.block(),
      failed = f.block(),
      opened = f.block(1),
      prior = f.block();
  late final ValueId heap, start, address;

  this {
    heap = entry.data(heapState);
    start = entry.read(heap, _start);
    entry.branch(start, prior, first);
    address = opened.parameters.single;
    var map = first, fresh = opened;
    if (handsOn) {
      final held = first.read(heap, _held);
      map = f.block();
      fresh = f.block(1);
      first.fork(held, opened.edge([held]), map.edge());
      opened.write(heap, _held, address);
    }
    _openArena(map, pages, map.number(mapped), failed, fresh);
    if (pages.unsaved case final advice?) {
      final rest = fresh.offset(fresh.parameters.single, _chunk);
      final bytes = fresh.number(mapped - _chunk);
      fresh.call(discardPages, [rest, bytes, fresh.number(advice)]);
    }
    if (handsOn) fresh.jump(opened, [fresh.parameters.single]);
    opened.write(heap, _start, address);
    if (pages.release case final release?) {
      opened.call(releaseAtUnload, [opened.data(release)]);
    }
    if (pages.watch case final watch?) opened.call(watch, []);
  }

  /// The start of the arena, which has room for [bytes] there.
  (WordBlock, ValueId) base(ValueId bytes) {
    opened.write(heap, _limit, opened.offset(address, _chunk));
    final ready = f.block(1), more = f.block(), done = f.block();
    opened.jump(ready, [address]);
    prior.jump(ready, [start]);
    final base = ready.parameters.single, after = ready.sum(base, bytes);
    final limit = ready.read(heap, _limit);
    ready.branch(ready.less(limit, after), more, done);
    // Room for some longer arrays saves calls of the system. What was there
    // before may end within a page.
    final end = more.offset(after, _chunk);
    _extendTo(more, pages, base, base, end);
    more.write(heap, _limit, end);
    more.end = Jump(done.edge());
    return (done, base);
  }

  /// Only the bounds and grant number can outlive this operation.
  (WordBlock, ValueId) reissue(ValueId bytes) {
    final (ready, base) = this.base(bytes);
    final claim = f.block();
    ready.branch(ready.less(ready.number(mapped), bytes), failed, claim);
    claim.grant(heap, claim.sum(base, bytes));
    return (claim, base);
  }
}

/// Gives [opened] the new memory.
void _openArena(
  WordBlock first,
  PageServices pages,
  ValueId bytes,
  WordBlock failed,
  WordBlock opened,
) {
  final address = _mapPages(first, pages, bytes);
  first.fork(
    first.equal(address, first.number(-1)),
    failed.edge(),
    opened.edge([address]),
  );
  _abort(failed);
}

/// Maps new pages, in place of those [at] an address if there is one.
ValueId _mapPages(
  WordBlock block,
  PageServices pages,
  ValueId bytes, {
  ValueId? at,
}) {
  if (pages.mapNew case final map? when at == null) {
    return block.call(map, [bytes]);
  }
  return block.call(pages.map, [
    at ?? block.number(0),
    bytes,
    // PROT_READ | PROT_WRITE
    block.number(pages.commit == null ? 3 : 0),
    // MAP_PRIVATE and MAP_FIXED
    block.number((at == null ? 2 : 0x12) | pages.anonymous),
    block.number(-1),
    block.number(0),
  ]);
}

/// The language leaves running out of memory to the implementation.
void _abort(WordBlock block) {
  block.end = Stop(block.call(exhaustHeap, []));
}

/// Ends the process because there is no memory.
const exhaustHeap = Declaration(library: 'dartc:runtime', name: 'exhaustHeap');

/// Tells why the process ends. The heap has no memory for a message then, so
/// the stack holds it, in words that the code writes.
LirFunction _reportExhausted(PageServices pages) {
  final f = WordBuilder(exhaustHeap), b = f.block();
  final text = b.add(StackSpace(_heapExhausted.length));
  for (var i = 0; i < _heapExhausted.length; i += 8) {
    var word = 0;
    for (var j = i + 7; j >= i; j--) {
      word = word << 8 | _heapExhausted.codeUnitAt(j);
    }
    b.write(text, i, b.number(word));
  }
  b.call(const Declaration(library: 'libc', name: 'write'), [
    b.number(errorOutput),
    text,
    b.number(_heapExhausted.length),
  ]);
  final status = pages.status;
  b.end = Stop(b.call(pages.end, [if (status != null) b.number(status)]));
  return f.finish();
}

const _heapExhausted = 'No memory for the heap.\n';
