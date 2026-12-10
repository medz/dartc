part of '../dartc_runtime.dart';

/// Marks what the stack's safepoints and the marked objects' reference fields
/// reach, then sweeps every block of every size. Marking ends when its stack
/// is empty, since an object is pushed only when it is first marked. A stack
/// word between this frame and the stack base is a frame object, which holds
/// no references.
LirFunction collect(PageServices pages, {required String anchor}) =>
    _Collector(pages, anchor).build();

final class _Collector(final PageServices pages, final String anchor) {
  final f = WordBuilder(collectGarbage);
  late final ValueId heap, here, base;

  LirFunction build() {
    final start = f.block(), prepare = f.block(), failed = f.block();
    final release = f.block();
    heap = start.add(DataAddress(heapState));
    here = start.add(FrameAddress());
    base = start.add(LoadWord(heap, .word));
    final count = start.add(LoadWord(heap, .word, 8));
    final finish = _finish();
    start.end = Branch(count, prepare.edge(), finish.edge());

    // Each object takes at least 16 bytes, so a word per 16 bytes of blocks
    // holds every object that can be marked.
    final bytes = prepare.add(MulI64(count, prepare.number(_blockBytes ~/ 2)));
    final stack = _mapPages(prepare, pages, bytes);
    final walk = _walk(prepare, _drain(prepare, stack, release));
    prepare.end = Branch(
      prepare.add(IsZeroI64(prepare.offset(stack, 1))),
      failed.edge(),
      walk.edge([here, stack]),
    );
    _abort(failed, pages);
    release.add(CallDirect(pages.unmap, [stack, bytes]));
    final sweep = _sweep(finish);
    release.end = Jump(sweep.edge([release.number(2)]));
    return f.finish();
  }

  /// Follows the frame records from this frame to the stack base. Each holds
  /// the caller's record and the return address, which a binary search finds
  /// among the safepoints.
  WordBlock _walk(WordBlock prepare, WordBlock drain) {
    final walk = f.block(2), frame = f.block(), search = f.block(2);
    final probe = f.block(), lower = f.block(), found = f.block(1);
    final table = prepare.add(DataAddress(heapSafepoints));
    final text = prepare.add(DataAddress(anchor));
    final entries = prepare.add(LoadWord(table, .word32));
    final keys = prepare.offset(table, 4);
    final width = prepare.add(MulI64(entries, prepare.number(4)));
    final starts = prepare.add(AddI64(keys, width));
    final slots = prepare.offset(prepare.add(AddI64(starts, width)), 4);

    final [record, top] = walk.parameters;
    walk.end = Branch(
      walk.add(SubI64(record, base)),
      frame.edge(),
      drain.edge([top]),
    );
    final caller = frame.add(LoadWord(record, .word));
    final returnAddress = frame.add(LoadWord(record, .word, 8));
    final key = frame.add(SubI64(returnAddress, text));
    frame.end = Jump(search.edge([frame.number(0), entries]));

    final [lo, hi] = search.parameters;
    search.end = Branch(
      search.add(SignedLessI64(lo, hi)),
      probe.edge(),
      walk.edge([caller, top]),
    );
    final sum = probe.add(AddI64(lo, hi));
    final middle = probe.add(UnsignedDivideI64(sum, probe.number(2)));
    final probed = _word32(probe, keys, middle);
    probe.end = Branch(
      probe.add(SignedLessI64(probed, key)),
      search.edge([probe.offset(middle, 1), hi]),
      lower.edge(),
    );
    lower.end = Branch(
      lower.add(SignedLessI64(key, probed)),
      search.edge([lo, middle]),
      found.edge([middle]),
    );
    final entry = found.parameters.single;
    final first = _word32(found, starts, entry);
    final last = _word32(found, starts, found.offset(entry, 1));
    final slot = _roots(slots, caller, last, walk);
    found.end = Jump(slot.edge([first, top]));
    return walk;
  }

  /// Marks and pushes the objects in the slots of one frame.
  WordBlock _roots(
    ValueId slots,
    ValueId caller,
    ValueId last,
    WordBlock walk,
  ) {
    final slot = f.block(2), root = f.block(), inside = f.block();
    final outside = f.block(), mark = f.block(), push = f.block();
    final [index, top] = slot.parameters;
    slot.end = Branch(
      slot.add(SignedLessI64(index, last)),
      root.edge(),
      walk.edge([caller, top]),
    );
    final distance = _word32(root, slots, index);
    final address = root.add(SubI64(caller, distance));
    final reference = root.add(LoadWord(address, .word));
    final skip = slot.edge([root.offset(index, 1), top]);
    root.end = Branch(reference, inside.edge(), skip);
    inside.end = Branch(
      inside.add(SignedLessI64(reference, here)),
      mark.edge(),
      outside.edge(),
    );
    outside.end = Branch(
      outside.add(SignedLessI64(reference, base)),
      skip,
      mark.edge(),
    );
    final header = mark.add(LoadWord(reference, .word));
    mark.end = Branch(
      mark.add(SignedLessI64(header, mark.number(0))),
      skip,
      push.edge(),
    );
    final marked = push.add(AddI64(header, push.number(_marked)));
    push.add(StoreWord(reference, marked, .word));
    push.add(StoreWord(top, reference, .word));
    push.end = Jump(slot.edge([push.offset(index, 1), push.offset(top, 8)]));
    return slot;
  }

  /// Pops marked objects and marks what their reference fields name.
  WordBlock _drain(WordBlock prepare, ValueId stack, WordBlock release) {
    final drain = f.block(1), pop = f.block(), field = f.block(2);
    final visit = f.block(), check = f.block(), child = f.block();
    final layouts = prepare.add(DataAddress(heapLayouts));
    final pending = drain.parameters.single;
    drain.end = Branch(
      drain.add(SubI64(pending, stack)),
      pop.edge(),
      release.edge(),
    );
    final popped = pop.offset(pending, -8);
    final object = pop.add(LoadWord(popped, .word));
    final header = pop.add(LoadWord(object, .word));
    final tag = pop.add(AddI64(header, pop.number(_marked)));
    final layout = pop.add(AddI64(layouts, _word32(pop, layouts, tag)));
    final fields = pop.add(LoadWord(layout, .word32));
    pop.end = Jump(field.edge([pop.number(0), popped]));

    final [n, top] = field.parameters;
    field.end = Branch(
      field.add(SignedLessI64(n, fields)),
      visit.edge(),
      drain.edge([top]),
    );
    final index = _word32(visit, visit.offset(layout, 4), n);
    final offset = visit.add(MulI64(index, visit.number(8)));
    final target = visit.add(
      LoadWord(visit.add(AddI64(object, offset)), .word, 8),
    );
    final skip = field.edge([visit.offset(n, 1), top]);
    visit.end = Branch(target, check.edge(), skip);
    final childHeader = check.add(LoadWord(target, .word));
    check.end = Branch(
      check.add(SignedLessI64(childHeader, check.number(0))),
      skip,
      child.edge(),
    );
    final marked = child.add(AddI64(childHeader, child.number(_marked)));
    child.add(StoreWord(target, marked, .word));
    child.add(StoreWord(top, target, .word));
    child.end = Jump(field.edge([child.offset(n, 1), child.offset(top, 8)]));
    return drain;
  }

  /// Visits each size in turn.
  WordBlock _sweep(WordBlock finish) {
    final sizes = f.block(1), size = f.block(), sized = f.block(1);
    final words = sizes.parameters.single;
    sizes.end = Branch(
      sizes.add(SignedLessI64(words, sizes.number(maxObjectWords + 1))),
      size.edge(),
      finish.edge(),
    );
    final offset = size.add(MulI64(words, size.number(_classBytes)));
    final record = size.offset(size.add(AddI64(heap, offset)), _classes);
    final newest = size.add(LoadWord(record, .word, _blocks));
    final blocks = _sweepBlocks(
      size,
      record,
      newest,
      size.add(MulI64(words, size.number(8))),
      sized,
    );
    size.end = Jump(blocks.edge([size.number(0), newest, size.number(0)]));
    sized.add(StoreWord(record, sized.parameters.single, .word, _free));
    sized.end = Jump(sizes.edge([sized.offset(words, 1)]));
    return sizes;
  }

  /// Unmarks live objects and links the others into a new free list. Only
  /// the newest block still allocates from its cursor; any other block left
  /// without live objects goes back to the system, with its free objects.
  WordBlock _sweepBlocks(
    WordBlock size,
    ValueId record,
    ValueId newest,
    ValueId cellBytes,
    WordBlock sized,
  ) {
    final blocks = f.block(3), block = f.block(), cells = f.block(3);
    final cell = f.block(), live = f.block(), dead = f.block();
    final swept = f.block(), unmap = f.block();
    final bumped = size.add(LoadWord(record, .word, _cursor));
    final [previous, current, list] = blocks.parameters;
    blocks.end = Branch(current, block.edge(), sized.edge([list]));
    final isNewest = block.add(IsZeroI64(block.add(SubI64(current, newest))));
    final end = block.add(
      SelectI64(isNewest, bumped, block.add(LoadWord(current, .word, 8))),
    );
    final first = block.offset(current, _blockHeader);
    block.end = Jump(cells.edge([first, list, isNewest]));

    final [at, free, kept] = cells.parameters;
    cells.end = Branch(
      cells.add(SignedLessI64(at, end)),
      cell.edge(),
      swept.edge(),
    );
    final header = cell.add(LoadWord(at, .word));
    final following = cell.add(AddI64(at, cellBytes));
    cell.end = Branch(
      cell.add(SignedLessI64(header, cell.number(0))),
      live.edge(),
      dead.edge(),
    );
    live.add(
      StoreWord(at, live.add(AddI64(header, live.number(_marked))), .word),
    );
    live.end = Jump(cells.edge([following, free, live.number(1)]));
    dead.add(StoreWord(at, free, .word, 8));
    dead.end = Jump(cells.edge([following, at, kept]));
    final next = swept.add(LoadWord(current, .word));
    swept.end = Branch(kept, blocks.edge([current, next, free]), unmap.edge());
    unmap.add(StoreWord(previous, next, .word));
    unmap.add(CallDirect(pages.unmap, [current, unmap.number(_blockBytes)]));
    final count = unmap.add(LoadWord(heap, .word, 8));
    unmap.add(StoreWord(heap, unmap.offset(count, -1), .word, 8));
    unmap.end = Jump(blocks.edge([previous, next, list]));
    return blocks;
  }

  /// The next collection waits until the heap has twice the blocks it kept.
  WordBlock _finish() {
    final finish = f.block();
    final count = finish.add(LoadWord(heap, .word, 8));
    finish.add(StoreWord(heap, finish.add(AddI64(count, count)), .word, 16));
    finish.end = Return(finish.number(0));
    return finish;
  }
}
