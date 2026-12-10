part of '../dartc_runtime.dart';

extension on _Collector {
  /// Visits each size of the old generation in turn.
  WordBlock _sweep(WordBlock finish) {
    final sizes = f.block(1), size = f.block(), sized = f.block(1);
    final entry = f.block();
    entry.end = Jump(sizes.edge([entry.number(2)]));
    final words = sizes.parameters.single;
    sizes.end = Branch(
      sizes.add(SignedLessI64(words, sizes.number(maxObjectWords + 1))),
      size.edge(),
      finish.edge(),
    );
    final offset = size.add(MulI64(words, size.number(_classBytes)));
    final record = size.offset(size.add(AddI64(heap, offset)), _classes);
    final newest = size.add(LoadWord(record, .word, _newest));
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
    return entry;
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
    live.add(StoreWord(at, live.offset(header, _marked), .word));
    live.end = Jump(cells.edge([following, free, live.number(1)]));
    dead.add(StoreWord(at, free, .word, 8));
    dead.end = Jump(cells.edge([following, at, kept]));
    final next = swept.add(LoadWord(current, .word));
    swept.end = Branch(kept, blocks.edge([current, next, free]), unmap.edge());
    unmap.add(StoreWord(previous, next, .word));
    unmap.add(CallDirect(pages.unmap, [current, unmap.number(_blockBytes)]));
    final count = unmap.add(LoadWord(heap, .word, _blocks));
    unmap.add(StoreWord(heap, unmap.offset(count, -1), .word, _blocks));
    unmap.end = Jump(blocks.edge([previous, next, list]));
    return blocks;
  }
}
