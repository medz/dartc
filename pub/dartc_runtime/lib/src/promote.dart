part of '../dartc_runtime.dart';

/// Gives the old copy of a young object. The first time, it copies the
/// object into a free object of its size or the newest block of that size,
/// mapping a block when there is neither, leaves the copy's address in the
/// young header and pushes the copy on the work stack, whose fields still
/// name young objects. A copy overwrites every word, so old objects need no
/// clearing.
LirFunction promote(PageServices pages) => _Promotion(pages).build();

final class _Promotion(final PageServices pages) {
  final f = WordBuilder(_promoteObject);
  late final ValueId heap, record;

  LirFunction build() {
    final start = f.block(1), forwarded = f.block(), copy = f.block();
    final take = f.block(), pop = f.block(), bump = f.block();
    final fits = f.block(), grow = f.block(), copied = f.block(1);
    final object = start.parameters.single;
    heap = start.add(DataAddress(heapState));
    final header = start.add(LoadWord(object, .word));
    start.end = Branch(
      start.add(SignedLessI64(header, start.number(0))),
      forwarded.edge(),
      copy.edge(),
    );
    forwarded.end = Return(
      forwarded.add(AddI64(header, forwarded.number(_marked))),
    );

    final layouts = copy.add(DataAddress(heapLayouts));
    final layout = copy.add(AddI64(layouts, _word32(copy, layouts, header)));
    final words = copy.add(LoadWord(layout, .word32));
    final size = copy.add(MulI64(words, copy.number(_classBytes)));
    record = copy.offset(copy.add(AddI64(heap, size)), _classes);
    final bytes = copy.add(MulI64(words, copy.number(8)));
    copy.end = Jump(take.edge());

    final free = take.add(LoadWord(record, .word, _free));
    take.end = Branch(free, pop.edge(), bump.edge());
    pop.add(StoreWord(record, pop.add(LoadWord(free, .word, 8)), .word));
    pop.end = Jump(copied.edge([free]));
    final cursor = bump.add(LoadWord(record, .word, _cursor));
    final after = bump.add(AddI64(cursor, bytes));
    final limit = bump.add(LoadWord(record, .word, _limit));
    bump.end = Branch(
      bump.add(SignedLessI64(limit, after)),
      grow.edge(),
      fits.edge(),
    );
    fits.add(StoreWord(record, after, .word, _cursor));
    fits.end = Jump(copied.edge([cursor]));
    _mapBlock(grow, take);

    final target = copied.parameters.single;
    final moved = _copy(copied, object, target, header, bytes);
    moved.add(StoreWord(object, moved.offset(target, _marked), .word));
    final promoted = moved.add(LoadWord(heap, .word, _promoted));
    moved.add(
      StoreWord(heap, moved.add(AddI64(promoted, bytes)), .word, _promoted),
    );
    final next = _push(f, moved, heap, target, _work);
    next.end = Return(target);
    return f.finish(signature: _returnsReference);
  }

  /// Writes [header] and the fields to [target], ending [from], and gives
  /// the block that follows.
  WordBlock _copy(
    WordBlock from,
    ValueId object,
    ValueId target,
    ValueId header,
    ValueId bytes,
  ) {
    final loop = f.block(1), word = f.block(), done = f.block();
    from.add(StoreWord(target, header, .word));
    from.end = Jump(loop.edge([from.number(8)]));
    final at = loop.parameters.single;
    loop.end = Branch(
      loop.add(SignedLessI64(at, bytes)),
      word.edge(),
      done.edge(),
    );
    final value = word.add(LoadWord(word.add(AddI64(object, at)), .word));
    word.add(StoreWord(word.add(AddI64(target, at)), value, .word));
    word.end = Jump(loop.edge([word.offset(at, 8)]));
    return done;
  }

  /// Maps a block and makes it the newest one of this size. The block it
  /// replaces ends where its bump cursor stopped.
  void _mapBlock(WordBlock grow, WordBlock take) {
    final failed = f.block(), link = f.block();
    final retire = f.block(), fresh = f.block();
    final block = _mapPages(grow, pages, grow.number(_blockBytes));
    grow.end = Branch(
      grow.add(IsZeroI64(grow.offset(block, 1))),
      failed.edge(),
      link.edge(),
    );
    _abort(failed, pages);
    final newest = link.add(LoadWord(record, .word, _newest));
    link.add(StoreWord(block, newest, .word));
    link.end = Branch(newest, retire.edge(), fresh.edge());
    final stopped = retire.add(LoadWord(record, .word, _cursor));
    retire.add(StoreWord(newest, stopped, .word, 8));
    retire.end = Jump(fresh.edge());
    final first = fresh.offset(block, _blockHeader);
    fresh.add(StoreWord(record, block, .word, _newest));
    fresh.add(StoreWord(record, first, .word, _cursor));
    fresh.add(
      StoreWord(record, fresh.offset(block, _blockBytes), .word, _limit),
    );
    final count = fresh.add(LoadWord(heap, .word, _blocks));
    fresh.add(StoreWord(heap, fresh.offset(count, 1), .word, _blocks));
    fresh.end = Jump(take.edge());
  }
}
