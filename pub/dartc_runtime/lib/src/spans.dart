part of '../dartc_runtime.dart';

extension on WordBlock {
  void charge(ValueId heap, ValueId lo, ValueId hi) {
    final spent = add(LoadWord(heap, .word, _spent));
    add(StoreWord(heap, add(AddI64(spent, distance(lo, hi))), .word, _spent));
  }

  // Row zero contains exact word sizes. Each subsequent row divides
  // one power-of-two interval into 64 equal bins.
  ValueId bucket(ValueId bytes) {
    final zeros = add(CountZerosI64(bytes));
    final high = add(ShiftLeftI64(bytes, zeros));
    final leading = add(UnsignedDivideI64(high, number(1 << 57)));
    final row = add(SubI64(number(63 - 9), zeros));
    final wide = advance(leading, row, 64);
    final words = add(UnsignedDivideI64(bytes, number(8)));
    return add(SelectI64(add(SignedLessI64(bytes, number(512))), words, wide));
  }

  ValueId rowOf(ValueId bin) => add(UnsignedDivideI64(bin, number(64)));
  ValueId head(ValueId index, ValueId bin) =>
      advance(offset(index, _rows * 8), bin, 8);
  ValueId bit(ValueId ordinal) =>
      add(ShiftLeftI64(number(1), add(SubI64(number(63), ordinal))));
}

/// The largest span heads each bin. At most the first bin can be too short.
void _takeSpan(
  WordBuilder f,
  WordBlock entry,
  ValueId heap,
  ValueId index,
  ValueId n,
  Edge miss,
  WordBlock found,
) {
  final bucket = f.block(), seek = f.block(1), select = f.block();
  final first = f.block(), pop = f.block();
  final top = entry.add(LoadWord(heap, .word, _top));
  entry.end = Branch(top, bucket.edge(), miss);
  bucket.end = Jump(seek.edge([bucket.bucket(n)]));
  final from = seek.parameters.single;
  final initial = seek.rowOf(from);
  final rows = seek.add(ShiftLeftI64(top, initial));
  seek.end = Branch(rows, select.edge(), miss);
  final row = select.add(AddI64(initial, select.add(CountZerosI64(rows))));
  final mask = select.advance(index, row, 8);
  final bits = select.add(LoadWord(mask, .word));
  final base = select.scaled(row, 64);
  final lower = select.larger(base, from);
  final available = select.add(ShiftLeftI64(bits, lower));
  select.end = Branch(
    available,
    first.edge(),
    seek.edge([select.offset(base, 64)]),
  );
  final bin = first.add(AddI64(lower, first.add(CountZerosI64(available))));
  final slot = first.head(index, bin);
  final run = first.add(LoadWord(slot, .word));
  final end = first.add(LoadWord(run, .word, 8));
  first.end = Branch(
    first.add(SignedLessI64(first.distance(run, end), n)),
    seek.edge([first.offset(bin, 1)]),
    pop.edge(),
  );
  final next = pop.add(LoadWord(run, .word));
  pop.add(StoreWord(slot, next, .word));
  // The same run leaves the bin whether it still has a successor,
  // empties its bin or empties the whole row. Transfer its two bounds once.
  final clear = f.block(), last = f.block(), claim = f.block();
  final take = claim.edge();
  pop.end = Branch(next, take, clear.edge());
  final rest = clear.add(SubI64(bits, clear.bit(bin)));
  clear.add(StoreWord(mask, rest, .word));
  clear.end = Branch(rest, take, last.edge());
  last.add(StoreWord(heap, last.add(SubI64(top, last.bit(row))), .word, _top));
  last.end = Jump(take);
  claim.end = Jump(found.edge([run, end]));
}

/// Below 1024 each bin has one exact size. In a wider bin skip each
/// group of equal sizes through the third word of its first span.
void _insert(
  WordBuilder f,
  WordBlock save,
  ValueId heap,
  ValueId index,
  WordBlock search,
  WordBlock sweep,
) {
  final [begin, stop, resume] = save.parameters;
  final length = save.distance(begin, stop);
  final bin = save.bucket(length);
  final slot = save.head(index, bin);
  final mark = f.block(), insert = f.block();
  final old = save.add(LoadWord(slot, .word));
  save.end = Branch(old, insert.edge(), mark.edge());
  final row = mark.rowOf(bin);
  final mask = mark.advance(index, row, 8);
  final bits = mark.add(LoadWord(mask, .word));
  mark.add(StoreWord(mask, mark.add(OrI64(bits, mark.bit(bin))), .word));
  final top = mark.add(LoadWord(heap, .word, _top));
  mark.add(StoreWord(heap, mark.add(OrI64(top, mark.bit(row))), .word, _top));
  mark.end = Jump(insert.edge());
  insert.add(StoreWord(begin, stop, .word, 8));
  final group = f.block(2), compare = f.block(), skip = f.block();
  final place = f.block(1), push = f.block(2);
  insert.end = Branch(
    insert.add(SignedLessI64(length, insert.number(1024))),
    push.edge([slot, old]),
    group.edge([slot, old]),
  );
  final [link, run] = group.parameters;
  group.end = Branch(run, compare.edge(), place.edge([begin]));
  final size = compare.distance(run, compare.add(LoadWord(run, .word, 8)));
  final tail = compare.add(LoadWord(run, .word, 16));
  final last = compare.add(
    SelectI64(compare.add(EqualI64(size, length)), tail, begin),
  );
  compare.end = Branch(
    compare.add(SignedLessI64(length, size)),
    skip.edge(),
    place.edge([last]),
  );
  skip.end = Jump(group.edge([tail, skip.add(LoadWord(tail, .word))]));
  place.add(StoreWord(begin, place.parameters.single, .word, 16));
  place.end = Jump(push.edge([link, run]));
  final [where, next] = push.parameters;
  push.add(StoreWord(begin, next, .word));
  push.add(StoreWord(where, begin, .word));
  push.end = Branch(resume, search.edge(), sweep.edge());
}

/// Sweep each run once. The index retains short runs. The unallocated
/// suffix stays at the frontier so growth can extend it in place.
final class _Refill() {
  final f = WordBuilder(_reuse);
  late final WordBlock sweep, save, found;
  late final ValueId heap, n, start, end;

  LirFunction build() {
    final entry = f.block(1);
    final search = f.block();
    sweep = f.block();
    final tail = f.block(), suffix = f.block();
    save = f.block(3);
    found = f.block(2);
    n = entry.parameters.single;
    heap = entry.add(DataAddress(heapState));
    start = entry.add(LoadWord(heap, .word, _start));
    end = entry.add(LoadWord(heap, .word, _end));
    final index = entry.offset(start, _reserve);
    final cursor = entry.add(LoadWord(heap, .word, _cursor));
    final limit = entry.add(LoadWord(heap, .word, _limit));
    final unused = entry.distance(cursor, limit);
    entry.end = Branch(
      entry.add(SignedLessI64(unused, entry.number(_minimum))),
      search.edge(),
      tail.edge(),
    );
    tail.charge(heap, limit, cursor);
    tail.end = Branch(
      tail.add(EqualI64(limit, end)),
      suffix.edge(),
      save.edge([cursor, limit, tail.number(1)]),
    );
    suffix.add(StoreWord(heap, cursor, .word, _scan));
    suffix.end = Jump(search.edge());
    _takeSpan(f, search, heap, index, n, sweep.edge(), found);

    _scanRuns();
    _insert(f, save, heap, index, search, sweep);

    final [lo, hi] = found.parameters;
    found.grant(heap, found.add(AddI64(lo, n)));
    found.charge(heap, lo, hi);
    found.add(StoreWord(heap, hi, .word, _limit));
    found.end = Return(lo);
    return f.finish();
  }

  void _scanRuns() {
    final at = sweep.add(LoadWord(heap, .word, _scan));
    final find = f.block(), miss = f.block(1);
    sweep.end = Branch(
      sweep.add(SignedLessI64(at, end)),
      find.edge(),
      miss.edge([end]),
    );
    final (read, p, q) = _emptyRun(f, find, start, end, at);
    read.add(StoreWord(heap, q, .word, _scan));
    final size = read.distance(p, q);
    final short = f.block(), gap = f.block();
    read.end = Branch(
      read.add(SignedLessI64(size, n)),
      short.edge(),
      found.edge([p, q]),
    );
    short.end = Branch(short.add(EqualI64(q, end)), miss.edge([p]), gap.edge());
    gap.end = Branch(
      gap.add(SignedLessI64(size, gap.number(_minimum))),
      sweep.edge(),
      save.edge([p, q, gap.number(0)]),
    );
    miss.add(StoreWord(heap, miss.parameters.single, .word, _cursor));
    miss.end = Return(miss.number(0));
  }
}

/// Resume after the previous grant. Both bounds are word aligned.
LirFunction _hole() {
  final f = WordBuilder(_nextHole);
  final entry = f.block(1);
  final heap = entry.add(DataAddress(heapState));
  final start = entry.add(LoadWord(heap, .word, _start));
  final end = entry.add(LoadWord(heap, .word, _end));
  final at = entry.parameters.single;
  final (b, cursor, limit) = _emptyRun(f, entry, start, end, at);
  b.grant(heap, cursor);
  b.add(StoreWord(heap, limit, .word, _limit));
  b.end = Return(cursor);
  return f.finish();
}

(WordBlock, ValueId, ValueId) _emptyRun(
  WordBuilder f,
  WordBlock entry,
  ValueId start,
  ValueId end,
  ValueId at,
) {
  final lines = entry.offset(start, _work - 8);
  final stop = entry.add(
    SubI64(
      lines,
      entry.add(
        UnsignedDivideI64(
          entry.distance(start, end),
          entry.number(8 * _granule),
        ),
      ),
    ),
  );
  final i = entry.add(
    UnsignedDivideI64(entry.distance(start, at), entry.number(_granule)),
  );
  final keep = entry.add(LoadWord(stop, .byte, 7));
  // Two free words followed by a busy one end both scans, even at capacity.
  entry.add(StoreWord(stop, entry.number(63), .byte, 7));
  final index = entry.scaled(
    entry.add(UnsignedDivideI64(i, entry.number(64))),
    8,
  );
  final base = entry.add(SubI64(lines, index));
  final offset = entry.add(SubProductI64(i, index, entry.number(8)));
  final scan = f.block(2), next = f.block(), test = f.block();
  final wide = f.block(), free = f.block();
  entry.end = Jump(scan.edge([base, offset]));
  final ptr = scan.parameters.first;
  final word = scan.add(LoadWord(ptr, .word));
  // A start needs two clear bits. The last bit can continue into
  // the next bitmap word, which the end scan checks.
  final following = scan.add(ShiftLeftI64(word, scan.number(1)));
  final busy = scan.add(OrI64(word, following));
  final starts = scan.add(SubI64(scan.number(-1), busy));
  final bits = scan.add(ShiftLeftI64(starts, scan.parameters.last));
  scan.end = Branch(bits, test.edge(), next.edge());
  final inside = test.offset(word, -_wideMark);
  test.end = Branch(
    test.add(UnsignedLessI64(inside, test.number(_wideMark ~/ 2))),
    wide.edge(),
    free.edge(),
  );
  wide.end = Jump(
    scan.edge([
      wide.add(SubProductI64(ptr, inside, wide.number(8))),
      wide.number(0),
    ]),
  );
  next.end = Jump(scan.edge([next.offset(ptr, -8), next.number(0)]));
  final count = free.add(CountZerosI64(bits));
  final bit = free.add(AddI64(scan.parameters.last, count));
  final first = free.advance(bit, free.distance(ptr, lines), 8);
  // The first free bit belongs to this word. Only an empty suffix
  // needs a later word to find the end of the run.
  final rest = free.add(ShiftLeftI64(word, bit));
  final more = f.block(1);
  final b = f.block(2);
  free.end = Branch(rest, b.edge([first, rest]), more.edge([ptr]));
  final p = more.offset(more.parameters.single, -8);
  final occupied = more.add(LoadWord(p, .word));
  final span = more.distance(p, lines);
  more.end = Branch(
    occupied,
    b.edge([more.scaled(span, 8), occupied]),
    more.edge([p]),
  );
  final endCount = b.add(CountZerosI64(b.parameters.last));
  final last = b.add(AddI64(b.parameters.first, endCount));
  b.add(StoreWord(stop, keep, .byte, 7));
  final cursor = b.advance(start, first, _granule);
  final to = b.advance(start, last, _granule);
  return (b, cursor, b.smaller(end, to));
}
