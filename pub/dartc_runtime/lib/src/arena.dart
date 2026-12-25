part of '../dartc_runtime.dart';

/// Both the first collection and later ones operate on one reservation.
/// A program without live roots can take its entire grant on the miss
/// edge itself. No call or frame walk is needed to reclaim the old grant.
final class _Arena(
  final WordBuilder f,
  WordBlock entry,
  PageServices pages,
  int mapped, {
  required bool handsOn,
}) {
  final first = f.block(),
      failed = f.block(),
      opened = f.block(1),
      prior = f.block();
  late final ValueId heap, start, address;

  this {
    heap = entry.add(DataAddress(heapState));
    start = entry.add(LoadWord(heap, .word, _start));
    entry.end = Branch(start, prior.edge(), first.edge());
    address = opened.parameters.single;
    var map = first;
    if (handsOn) {
      final held = first.read(heap, _held);
      map = f.block();
      first.end = Branch(held, opened.edge([held]), map.edge());
      opened.write(heap, _held, address);
    }
    _openArena(map, pages, map.number(mapped), failed, opened);
    opened.add(StoreWord(heap, address, .word, _start));
    if (pages.release case final release?) {
      opened.add(
        CallDirect(releaseAtUnload, [opened.add(DataAddress(release))]),
      );
    }
  }

  (WordBlock, ValueId) base() {
    final ready = f.block(1);
    opened.end = Jump(ready.edge([address]));
    prior.end = Jump(ready.edge([start]));
    return (ready, ready.parameters.single);
  }

  /// Only the bounds and grant number can outlive this operation.
  (WordBlock, ValueId) reissue(ValueId bytes) {
    opened.add(StoreWord(heap, opened.offset(address, _chunk), .word, _limit));
    final (ready, base) = this.base();
    final claim = f.block();
    ready.end = Branch(
      ready.add(SignedLessI64(ready.number(_reserve), bytes)),
      failed.edge(),
      claim.edge(),
    );
    final after = claim.add(AddI64(base, bytes));
    final high = claim.larger(after, claim.add(LoadWord(heap, .word, _limit)));
    claim.add(StoreWord(heap, high, .word, _limit));
    claim.grant(heap, after);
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
  first.end = Branch(
    first.add(EqualI64(address, first.number(-1))),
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
}) => block.add(
  CallDirect(pages.map, [
    at ?? block.number(0),
    bytes,
    // PROT_READ | PROT_WRITE
    block.number(pages.commit == null ? 3 : 0),
    // MAP_PRIVATE and MAP_FIXED
    block.number((at == null ? 2 : 0x12) | pages.anonymous),
    block.number(-1),
    block.number(0),
  ]),
);

/// The language leaves running out of memory to the implementation.
void _abort(WordBlock block) {
  block.end = Stop(block.add(CallDirect(_exhaustHeap, [])));
}

const _exhaustHeap = Declaration(library: 'dartc:runtime', name: 'exhaustHeap');

/// Tells why the process ends. The heap has no memory for a message then, so
/// the stack holds it, in words that the code writes.
LirFunction _reportExhausted(PageServices pages) {
  final f = WordBuilder(_exhaustHeap), b = f.block();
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
