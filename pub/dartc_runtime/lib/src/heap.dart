part of '../dartc_runtime.dart';

/// Allocates an object from its class tag and size in words.
const allocateObject = (library: 'dartc:runtime', name: 'allocate');
const collectGarbage = (library: 'dartc:runtime', name: 'collect');

/// The isolate's heap: the stack base, the number of blocks, the block count
/// that starts the next collection, then one record per object size.
const heapState = 'dartc.heap';

/// Per class tag, the fields that hold references.
const heapLayouts = 'dartc.layouts';

/// Per return address of a call that can collect, the reference slots.
const heapSafepoints = 'dartc.safepoints';

/// The largest object, in words, that a block holds.
const maxObjectWords = 64;

const _classes = 24, _classBytes = 32;
const heapStateBytes = _classes + _classBytes * (maxObjectWords + 1);

/// Blocks are mapped together and hold objects of one size after a header
/// that links the next block and records where its objects end.
const _blockBytes = 1 << 16, _blockHeader = 16;

// A size class record: free list, bump cursor, bump limit, newest block.
const _free = 0, _cursor = 8, _limit = 16, _blocks = 24;

/// Set in the header of an object while a collection has marked it.
const _marked = -0x8000000000000000;

/// A header word and the fields. A free object needs its second word for the
/// free list.
int objectWords(int fields) => fields < 1 ? 2 : fields + 1;

/// The system calls that map and release pages, and that end the process.
typedef PageServices = ({
  Declaration map,
  Declaration unmap,
  Declaration abort,
  int anonymous,
});

/// Takes the first free object of its size, or the next one from the newest
/// block, or else collects and maps a block. Only reused objects need their
/// fields cleared, since mapped pages start zeroed.
///
/// A collection starts when a new block is needed and the heap already has
/// twice the blocks that the last collection kept, or before every
/// allocation when [everyAllocation].
LirFunction allocate(PageServices pages, {required bool everyAllocation}) =>
    _Allocator(pages, everyAllocation).build();

/// Records the frame of the outermost Dart call, where stack walks stop.
void recordStackBase(WordBlock block) => block.add(
  StoreWord(
    block.add(DataAddress(heapState)),
    block.add(FrameAddress()),
    .word,
  ),
);

final class _Allocator(final PageServices pages, final bool everyAllocation) {
  final f = WordBuilder(allocateObject);
  late final ValueId heap, record;

  LirFunction build() {
    final start = f.block(2), proceed = f.block(), reuse = f.block(1);
    final clear = f.block(1), finish = f.block(1), bump = f.block();
    final take = f.block(), slow = f.block(), collect = f.block();
    final [tag, words] = start.parameters;
    heap = start.add(DataAddress(heapState));
    final size = start.add(MulI64(words, start.number(_classBytes)));
    record = start.offset(start.add(AddI64(heap, size)), _classes);
    final bytes = start.add(MulI64(words, start.number(8)));
    start.end = Jump(everyAllocation ? collect.edge() : proceed.edge());

    final free = proceed.add(LoadWord(record, .word, _free));
    proceed.end = Branch(free, reuse.edge([free]), bump.edge());

    final object = reuse.parameters.single;
    reuse.add(StoreWord(record, reuse.add(LoadWord(object, .word, 8)), .word));
    final end = reuse.add(AddI64(object, bytes));
    reuse.end = Jump(clear.edge([reuse.offset(object, 8)]));
    final word = clear.parameters.single;
    clear.add(StoreWord(word, clear.number(0), .word));
    final next = clear.offset(word, 8);
    clear.end = Branch(
      clear.add(SignedLessI64(next, end)),
      clear.edge([next]),
      finish.edge([object]),
    );
    finish.add(StoreWord(finish.parameters.single, tag, .word));
    finish.end = Return(finish.parameters.single);

    final cursor = bump.add(LoadWord(record, .word, _cursor));
    final after = bump.add(AddI64(cursor, bytes));
    final limit = bump.add(LoadWord(record, .word, _limit));
    bump.end = Branch(
      bump.add(SignedLessI64(limit, after)),
      slow.edge(),
      take.edge(),
    );
    take.add(StoreWord(record, after, .word, _cursor));
    take.end = Jump(finish.edge([cursor]));

    final grow = _grow(bump);
    if (everyAllocation) {
      slow.end = Jump(grow.edge());
    } else {
      final blocks = slow.add(LoadWord(heap, .word, 8));
      final threshold = slow.add(LoadWord(heap, .word, 16));
      slow.end = Branch(
        slow.add(SignedLessI64(blocks, threshold)),
        grow.edge(),
        collect.edge(),
      );
    }
    collect.add(CallDirect(collectGarbage, []));
    if (everyAllocation) {
      collect.end = Jump(proceed.edge());
    } else {
      final kept = collect.add(LoadWord(record, .word, _free));
      collect.end = Branch(kept, reuse.edge([kept]), grow.edge());
    }
    return f.finish(signature: const CallSignature(returnsReference: true));
  }

  /// Maps a block and makes it the newest one of this size. The block it
  /// replaces ends where its bump cursor stopped.
  WordBlock _grow(WordBlock bump) {
    final grow = f.block(), failed = f.block(), link = f.block();
    final retire = f.block(), fresh = f.block();
    final block = _mapPages(grow, pages, grow.number(_blockBytes));
    grow.end = Branch(
      grow.add(IsZeroI64(grow.offset(block, 1))),
      failed.edge(),
      link.edge(),
    );
    _abort(failed, pages);
    final newest = link.add(LoadWord(record, .word, _blocks));
    link.add(StoreWord(block, newest, .word));
    link.end = Branch(newest, retire.edge(), fresh.edge());
    final stopped = retire.add(LoadWord(record, .word, _cursor));
    retire.add(StoreWord(newest, stopped, .word, 8));
    retire.end = Jump(fresh.edge());
    final first = fresh.offset(block, _blockHeader);
    fresh.add(StoreWord(record, block, .word, _blocks));
    fresh.add(StoreWord(record, first, .word, _cursor));
    fresh.add(
      StoreWord(record, fresh.offset(block, _blockBytes), .word, _limit),
    );
    final count = fresh.add(LoadWord(heap, .word, 8));
    fresh.add(StoreWord(heap, fresh.offset(count, 1), .word, 8));
    fresh.end = Jump(bump.edge());
    return grow;
  }
}

ValueId _mapPages(WordBlock block, PageServices pages, ValueId bytes) =>
    block.add(
      CallDirect(pages.map, [
        block.number(0),
        bytes,
        block.number(3), // PROT_READ | PROT_WRITE
        block.number(2 | pages.anonymous), // MAP_PRIVATE
        block.number(-1),
        block.number(0),
      ]),
    );

/// The language leaves running out of memory to the implementation.
void _abort(WordBlock block, PageServices pages) {
  block.add(CallDirect(pages.abort, []));
  block.end = Return(block.number(0));
}

ValueId _word32(WordBlock block, ValueId base, ValueId index) => block.add(
  LoadWord(
    block.add(AddI64(base, block.add(MulI64(index, block.number(4))))),
    .word32,
  ),
);
