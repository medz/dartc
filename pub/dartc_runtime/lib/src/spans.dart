part of '../dartc_runtime.dart';

extension on WordBlock {
  void charge(ValueId heap, ValueId lo, ValueId hi) {
    final spent = add(LoadWord(heap, .word, _spent));
    add(StoreWord(heap, add(AddI64(spent, distance(lo, hi))), .word, _spent));
  }

  ValueId bucket(ValueId bytes) {
    final row = add(
      SubI64(
        number(_cutoff ~/ 8 + 63 - _bucketShift),
        add(CountZerosI64(bytes)),
      ),
    );
    final small = add(UnsignedDivideI64(bytes, number(8)));
    return add(
      SelectI64(add(SignedLessI64(bytes, number(_cutoff))), small, row),
    );
  }

  ValueId head(ValueId heap, ValueId ordinal) =>
      advance(offset(heap, _free), ordinal, 8);
  ValueId bit(ValueId ordinal) =>
      add(ShiftLeftI64(number(1), add(SubI64(number(63), ordinal))));
}

/// Pushes are constant time. Only the request's own size class can
/// contain a shorter run. Follow its links before looking at a larger
/// class, leaving the skipped runs available for smaller requests.
void _takeSpan(
  WordBuilder f,
  WordBlock entry,
  ValueId heap,
  ValueId n,
  Edge miss,
  WordBlock found,
) {
  final bucket = f.block(), seek = f.block(1), select = f.block();
  final scan = f.block(1), check = f.block(), pop = f.block();
  final top = entry.add(LoadWord(heap, .word, _top));
  entry.end = Branch(top, bucket.edge(), miss);
  bucket.end = Jump(seek.edge([bucket.bucket(n)]));
  final from = seek.parameters.single;
  final bits = seek.add(ShiftLeftI64(top, from));
  seek.end = Branch(bits, select.edge(), miss);
  final idx = select.add(AddI64(from, select.add(CountZerosI64(bits))));
  final slot = select.head(heap, idx);
  select.end = Jump(scan.edge([slot]));
  final link = scan.parameters.single;
  final run = scan.add(LoadWord(link, .word));
  scan.end = Branch(run, check.edge(), seek.edge([scan.offset(idx, 1)]));
  final end = check.add(LoadWord(run, .word, 8));
  check.end = Branch(
    check.add(SignedLessI64(check.distance(run, end), n)),
    scan.edge([run]),
    pop.edge(),
  );
  pop.add(StoreWord(link, pop.add(LoadWord(run, .word)), .word));
  final occupied = pop.add(LoadWord(slot, .word));
  final clear = f.block();
  final take = found.edge([run, end]);
  pop.end = Branch(occupied, take, clear.edge());
  final empty = clear.add(SubI64(top, clear.bit(idx)));
  clear.add(StoreWord(heap, empty, .word, _top));
  clear.end = Jump(take);
}

void _insert(
  WordBuilder f,
  WordBlock save,
  ValueId heap,
  WordBlock search,
  WordBlock sweep,
) {
  final [begin, stop, resume] = save.parameters;
  final length = save.distance(begin, stop);
  final ordinal = save.bucket(length);
  final slot = save.head(heap, ordinal);
  final mark = f.block(), insert = f.block();
  final old = save.add(LoadWord(slot, .word));
  save.end = Branch(old, insert.edge(), mark.edge());
  final top = mark.add(LoadWord(heap, .word, _top));
  mark.add(
    StoreWord(heap, mark.add(OrI64(top, mark.bit(ordinal))), .word, _top),
  );
  mark.end = Jump(insert.edge());
  insert.add(StoreWord(begin, stop, .word, 8));
  insert.add(StoreWord(begin, old, .word));
  insert.add(StoreWord(slot, begin, .word));
  insert.end = Branch(resume, search.edge(), sweep.edge());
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
    _takeSpan(f, search, heap, n, sweep.edge(), found);

    _scanRuns();
    _insert(f, save, heap, search, sweep);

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
  final scan = f.block(2), next = f.block(), free = f.block();
  entry.end = Jump(scan.edge([base, offset]));
  final ptr = scan.parameters.first;
  final word = scan.add(LoadWord(ptr, .word));
  // A start needs two clear bits. The last bit can continue into
  // the next bitmap word, which the end scan checks.
  final following = scan.add(ShiftLeftI64(word, scan.number(1)));
  final busy = scan.add(OrI64(word, following));
  final starts = scan.add(SubI64(scan.number(-1), busy));
  final bits = scan.add(ShiftLeftI64(starts, scan.parameters.last));
  scan.end = Branch(bits, free.edge(), next.edge());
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
