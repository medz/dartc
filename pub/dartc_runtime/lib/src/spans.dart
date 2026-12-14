part of '../dartc_runtime.dart';

extension on WordBlock {
  void charge(ValueId heap, ValueId lo, ValueId hi) {
    final spent = add(LoadWord(heap, .word, _spent));
    add(StoreWord(heap, add(AddI64(spent, distance(lo, hi))), .word, _spent));
  }

  ValueId bucket(ValueId bytes) {
    final row = add(
      SubI64(number(_group ~/ 8 + 63 - _groupShift), add(CountZerosI64(bytes))),
    );
    final small = add(UnsignedDivideI64(bytes, number(8)));
    return add(
      SelectI64(add(SignedLessI64(bytes, number(_group))), small, row),
    );
  }

  ValueId head(ValueId heap, ValueId ordinal) =>
      advance(offset(heap, _free), ordinal, 8);
  ValueId page(ValueId ordinal) => add(UnsignedDivideI64(ordinal, number(64)));
  ValueId bitmap(ValueId heap, ValueId index) =>
      advance(offset(heap, _occupied), index, 8);
  ValueId bit(ValueId ordinal) =>
      add(ShiftLeftI64(number(1), add(SubI64(number(63), ordinal))));
}

/// Chains run from shortest to longest. For wide runs a third word points
/// to the last run of equal length. Insertion and lookup step over whole
/// groups, regardless of how many copies of a size are available.
void _position(
  WordBuilder f,
  WordBlock entry,
  ValueId slot,
  ValueId bytes,
  WordBlock done,
) {
  final group = f.block(1), test = f.block(), skip = f.block();
  entry.end = Jump(group.edge([slot]));
  final link = group.parameters.single;
  final run = group.add(LoadWord(link, .word));
  group.end = Branch(run, test.edge(), done.edge([link, run]));
  final length = test.distance(run, test.add(LoadWord(run, .word, 8)));
  test.end = Branch(
    test.add(SignedLessI64(length, bytes)),
    skip.edge(),
    done.edge([link, run]),
  );
  skip.end = Jump(group.edge([skip.add(LoadWord(run, .word, 16))]));
}

void _takeSpan(
  WordBuilder f,
  WordBlock entry,
  ValueId heap,
  ValueId n,
  Edge miss,
  WordBlock found,
) {
  final bucket = f.block(),
      seek = f.block(1),
      select = f.block(1),
      check = f.block(2),
      pop = f.block(2);
  final top = entry.add(LoadWord(heap, .word, _top));
  entry.end = Branch(top, bucket.edge(), miss);
  final first = bucket.bucket(n);
  bucket.end = Jump(seek.edge([first]));
  final from = seek.parameters.single;
  final row = seek.page(from);
  // Search the requested row directly. Only a miss needs the summary,
  // and then the selected row has no classes to exclude.
  final here = seek.add(LoadWord(seek.bitmap(heap, row), .word));
  final bits = seek.add(ShiftLeftI64(here, from));
  final skip = f.block(), later = f.block(), hit = f.block();
  seek.end = Branch(bits, hit.edge(), skip.edge());
  hit.end = Jump(
    select.edge([hit.add(AddI64(from, hit.add(CountZerosI64(bits))))]),
  );
  final next = skip.offset(row, 1);
  final rest = skip.add(ShiftLeftI64(top, next));
  skip.end = Branch(rest, later.edge(), miss);
  final following = later.add(AddI64(next, later.add(CountZerosI64(rest))));
  final available = later.add(LoadWord(later.bitmap(heap, following), .word));
  final index = later.add(
    AddI64(later.scaled(following, 64), later.add(CountZerosI64(available))),
  );
  later.end = Jump(select.edge([index]));
  final idx = select.parameters.single;
  final slot = select.head(heap, idx);
  final inClass = select.add(EqualI64(first, idx));
  final separate = select.add(SignedLessI64(n, select.number(_group)));
  final need = select.add(SelectI64(separate, select.number(0), inClass));
  final inspect = f.block(), direct = f.block();
  select.end = Branch(need, inspect.edge(), direct.edge());
  direct.end = Jump(pop.edge([slot, direct.add(LoadWord(slot, .word))]));
  _position(f, inspect, slot, n, check);
  final [link, foundAt] = check.parameters;
  check.end = Branch(
    foundAt,
    pop.edge([link, foundAt]),
    seek.edge([check.offset(first, 1)]),
  );
  final [prev, run] = pop.parameters;
  final after = pop.add(LoadWord(run, .word));
  pop.add(StoreWord(prev, after, .word));
  final occupied = pop.add(LoadWord(slot, .word));
  final clear = f.block(), last = f.block();
  final take = found.edge([run, pop.add(LoadWord(run, .word, 8))]);
  pop.end = Branch(occupied, take, clear.edge());
  final r = clear.page(idx);
  final mask = clear.bitmap(heap, r);
  final word = clear.add(LoadWord(mask, .word));
  final marked = clear.add(SubI64(word, clear.bit(idx)));
  clear.add(StoreWord(mask, marked, .word));
  clear.end = Branch(marked, take, last.edge());
  final empty = last.add(SubI64(top, last.bit(r)));
  last.add(StoreWord(heap, empty, .word, _top));
  last.end = Jump(take);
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
  final r = mark.page(ordinal);
  final map = mark.bitmap(heap, r);
  final word = mark.add(LoadWord(map, .word));
  mark.add(StoreWord(map, mark.add(OrI64(word, mark.bit(ordinal))), .word));
  mark.add(StoreWord(heap, mark.add(OrI64(top, mark.bit(r))), .word, _top));
  mark.end = Jump(insert.edge());
  insert.add(StoreWord(begin, stop, .word, 8));
  final small = f.block(), large = f.block(), push = f.block(2);
  insert.end = Branch(
    insert.add(SignedLessI64(length, insert.number(_group))),
    small.edge(),
    large.edge(),
  );
  small.end = Jump(push.edge([slot, old]));
  final at = f.block(2),
      compare = f.block(),
      group = f.block(1),
      same = f.block();
  _position(f, large, slot, length, at);
  final [link, run] = at.parameters;
  at.end = Branch(run, compare.edge(), group.edge([begin]));
  final size = compare.distance(run, compare.add(LoadWord(run, .word, 8)));
  compare.end = Branch(
    compare.add(EqualI64(size, length)),
    same.edge(),
    group.edge([begin]),
  );
  same.end = Jump(group.edge([same.add(LoadWord(run, .word, 16))]));
  group.add(StoreWord(begin, group.parameters.single, .word, 16));
  group.end = Jump(push.edge([link, run]));
  final [where, successor] = push.parameters;
  push.add(StoreWord(begin, successor, .word));
  push.add(StoreWord(where, begin, .word));
  push.end = Branch(
    resume,
    search.edge(),
    sweep.edge([push.add(LoadWord(heap, .word, _scan))]),
  );
}

/// A whole empty word provides 1 KiB. A run of 2 KiB or more
/// necessarily includes one. Sweep those runs first, then smaller ones.
/// Both cursors stop at the low frontier frozen by the last collection.
/// The upper cursor advances independently towards the reservation end.
final class _Refill() {
  static const page = 64 * _granule;
  final f = WordBuilder(_reuse);
  late final WordBlock sweep, save, found;
  late final ValueId heap, n, start, end;

  LirFunction build() {
    final entry = f.block(1);
    final search = f.block();
    sweep = f.block(1);
    final tail = f.block();
    save = f.block(3);
    found = f.block(2);
    n = entry.parameters.single;
    heap = entry.add(DataAddress(heapState));
    final scan = entry.add(LoadWord(heap, .word, _scan));
    start = entry.add(LoadWord(heap, .word, _start));
    end = entry.add(LoadWord(heap, .word, _edge));
    // A zero request starts a new sweep. The old cursor has expired.
    final cursor = entry.add(LoadWord(heap, .word, _cursor));
    final limit = entry.add(LoadWord(heap, .word, _limit));
    final unused = entry.distance(cursor, limit);
    entry.end = Branch(
      entry.add(
        SelectI64(
          entry.add(SignedLessI64(unused, entry.number(_granule))),
          entry.number(0),
          n,
        ),
      ),
      tail.edge(),
      search.edge(),
    );
    tail.charge(heap, limit, cursor);
    tail.end = Jump(save.edge([cursor, limit, tail.number(1)]));
    _takeSpan(f, search, heap, n, sweep.edge([scan]), found);

    _scanRuns();
    _insert(f, save, heap, search, sweep);

    final [lo, hi] = found.parameters;
    found.grant(heap, lo);
    found.charge(heap, lo, hi);
    found.add(StoreWord(heap, hi, .word, _limit));
    found.end = Return(found.distance(lo, hi));
    return f.finish();
  }

  void _scanRuns() {
    final find = f.block();
    final at = sweep.parameters.single;
    final back = sweep.add(LoadWord(heap, .word, _bscan));
    final stop = sweep.offset(start, _reserve);
    final pending = sweep.add(SignedLessI64(back, stop));
    final small = sweep.add(SignedLessI64(n, sweep.number(_wide)));

    final ahead = sweep.add(LoadWord(heap, .word, _ahead));
    final floor = sweep.larger(at, ahead);
    final coarse = sweep.add(SignedLessI64(floor, end));
    final front = sweep.add(
      SelectI64(small, sweep.add(SignedLessI64(at, end)), coarse),
    );
    final far = sweep.add(
      SelectI64(
        front,
        sweep.add(SelectI64(small, sweep.number(0), pending)),
        pending,
      ),
    );
    final low = sweep.add(SelectI64(far, back, at));
    final high = sweep.add(SelectI64(far, stop, end));
    sweep.end = Branch(
      sweep.add(SelectI64(front, front, pending)),
      find.edge(),
      _singles(_remainder()).edge(),
    );
    // The first request has no width. Start at the first free line.
    // Prefer whole free words once the caller has supplied a width.
    final sized = find.add(SelectI64(n, coarse, find.number(0)));
    final fine = find.add(
      SelectI64(far, far, find.add(SubI64(find.number(1), sized))),
    );
    final large = f.block(), smallScan = f.block(), begin = f.block(1);
    find.end = Branch(fine, smallScan.edge(), large.edge());
    smallScan.end = Jump(begin.edge([low]));
    _word(large, begin, floor, at);
    _offer(begin, low, high, ahead, far, fine, at);
  }

  // One free line between two occupied neighbours cannot help a
  // larger request. The occupancy word itself indexes all such gaps.
  WordBlock _singles(WordBlock miss) {
    final probe = f.block(), first = f.block(), scan = f.block(1);
    final inspect = f.block(),
        later = f.block(),
        hit = f.block(),
        empty = f.block();
    probe.end = Branch(
      probe.add(SignedLessI64(probe.number(_granule), n)),
      miss.edge(),
      first.edge(),
    );
    final limit = first.lineIndex(start, end);
    final lines = first.offset(start, _work - 8);
    first.end = Jump(
      scan.edge([first.add(LoadWord(heap, .word, _singleNext))]),
    );
    final i = scan.parameters.single;
    scan.end = Branch(
      scan.add(SignedLessI64(i, limit)),
      inspect.edge(),
      empty.edge(),
    );
    final row = inspect.add(UnsignedDivideI64(i, inspect.number(64)));
    final ptr = inspect.add(SubI64(lines, inspect.scaled(row, 8)));
    final word = inspect.add(LoadWord(ptr, .word));
    ValueId flip(ValueId x) => inspect.add(SubI64(inspect.number(-1), x));
    final left = inspect.add(UnsignedDivideI64(word, inspect.number(2)));
    final right = inspect.add(ShiftLeftI64(word, inspect.number(1)));
    final excluded = inspect.add(
      OrI64(word, inspect.add(OrI64(flip(left), flip(right)))),
    );
    final bits = inspect.add(ShiftLeftI64(flip(excluded), i));
    inspect.end = Branch(bits, hit.edge(), later.edge());
    later.end = Jump(scan.edge([later.scaled(later.offset(row, 1), 64)]));
    final index = hit.add(AddI64(i, hit.add(CountZerosI64(bits))));
    final at = hit.advance(start, index, _granule);
    hit.add(StoreWord(heap, hit.offset(index, 1), .word, _singleNext));
    hit.end = Jump(found.edge([at, hit.offset(at, _granule)]));
    empty.add(StoreWord(heap, limit, .word, _singleNext));
    empty.end = Jump(miss.edge());
    return probe;
  }

  // Claim a residue from a fixed-size group only when the sweep and
  // size index are exhausted. The caller charges its new grant once.
  WordBlock _remainder() {
    final miss = found.edge([end, end]);
    final probe = f.block(),
        slots = f.block(1),
        test = f.block(),
        take = f.block();
    probe.end = Branch(
      probe.add(SignedLessI64(probe.number(_group), n)),
      miss,
      slots.edge([probe.offset(heap, _leases)]),
    );
    final ptr = slots.parameters.single;
    slots.end = Branch(
      slots.add(SignedLessI64(ptr, slots.offset(heap, _occupied))),
      test.edge(),
      miss,
    );
    final current = test.add(LoadWord(ptr, .word)),
        limit = test.add(LoadWord(ptr, .word, 8));
    final room = test.distance(current, limit);
    final extent = test.add(SelectI64(n, n, test.number(_granule)));
    test.end = Branch(
      test.add(SignedLessI64(room, extent)),
      slots.edge([test.offset(ptr, 16)]),
      take.edge(),
    );
    take.add(StoreWord(ptr, limit, .word));
    take.charge(heap, limit, current);
    take.end = Jump(found.edge([current, limit]));
    return probe;
  }

  // Include the free suffix of the preceding word without going
  // behind either low cursor.
  void _word(WordBlock large, WordBlock begin, ValueId floor, ValueId at) {
    final block = f.block(1),
        check = f.block(),
        more = f.block(),
        match = f.block(),
        noGap = f.block();
    final i = large.add(
      UnsignedDivideI64(
        large.offset(large.distance(start, floor), page - 1),
        large.number(page),
      ),
    );
    final lines = large.offset(start, _work - 8);
    final stopWord = large.add(
      SubI64(
        lines,
        large.add(
          UnsignedDivideI64(
            large.distance(start, end),
            large.number(page ~/ 8),
          ),
        ),
      ),
    );
    final boundary = large.add(SubI64(lines, large.scaled(i, 8)));
    large.end = Jump(block.edge([boundary]));
    final word = block.parameters.single;
    block.end = Branch(
      block.add(SignedLessI64(stopWord, word)),
      check.edge(),
      noGap.edge(),
    );
    check.end = Branch(
      check.add(LoadWord(word, .word)),
      more.edge(),
      match.edge(),
    );
    more.end = Jump(block.edge([more.offset(word, -8)]));
    noGap.add(StoreWord(heap, end, .word, _ahead));
    noGap.end = Jump(sweep.edge([at]));
    final previous = f.block();
    match.end = Branch(
      match.add(EqualI64(word, lines)),
      begin.edge([start]),
      previous.edge(),
    );
    final extra = previous.add(
      CountZerosI64(previous.add(LoadWord(word, .word, 8)), trailing: true),
    );
    final index = previous.add(
      SubI64(previous.scaled(previous.distance(word, lines), 8), extra),
    );
    final left = previous.advance(start, index, _granule);
    previous.end = Jump(begin.edge([previous.larger(left, floor)]));
  }

  // Only an earlier run containing a whole word has already been
  // offered. Keep smaller skipped runs in the size index.
  void _offer(
    WordBlock begin,
    ValueId low,
    ValueId high,
    ValueId ahead,
    ValueId far,
    ValueId fine,
    ValueId at,
  ) {
    final (read, head, q) = _emptyRun(
      f,
      begin,
      start,
      high,
      begin.parameters.single,
      upper: far,
    );
    final p = read.larger(head, low);
    final smallPass = read.add(SelectI64(far, read.number(0), fine));
    final next = read.add(SelectI64(smallPass, q, at));
    final which = read.add(
      SelectI64(
        fine,
        read.add(SelectI64(far, read.number(_bscan), read.number(_scan))),
        read.number(_ahead),
      ),
    );
    read.add(StoreWord(read.add(AddI64(heap, which)), q, .word));
    final size = read.distance(p, q);
    final available = f.block(),
        success = f.block(),
        clip = f.block(),
        filter = f.block(),
        seen = f.block();
    read.end = Branch(
      read.add(SignedLessI64(size, read.number(_granule))),
      sweep.edge([next]),
      filter.edge(),
    );
    final visited = filter.add(SignedLessI64(p, ahead));
    filter.end = Branch(visited, seen.edge(), available.edge());
    final l = seen.add(
      UnsignedDivideI64(
        seen.offset(seen.distance(start, p), page - 1),
        seen.number(page),
      ),
    );
    final r = seen.add(
      UnsignedDivideI64(seen.distance(start, q), seen.number(page)),
    );
    seen.end = Branch(
      seen.add(SignedLessI64(l, r)),
      sweep.edge([q]),
      available.edge(),
    );
    available.end = Branch(
      available.add(SignedLessI64(size, n)),
      save.edge([p, q, available.number(0)]),
      success.edge(),
    );
    final whole = success.add(SignedLessI64(n, success.number(_wide)));
    final hit = found.edge([p, q]);
    success.end = Branch(
      success.add(SelectI64(whole, success.number(0), far)),
      clip.edge(),
      hit,
    );
    final done = clip.add(AddI64(p, n));
    clip.add(StoreWord(heap, done, .word, _bscan));
    clip.end = Jump(found.edge([p, done]));
  }
}

/// Moves the cursor and limit to the first run of lines without marked
/// objects that starts at or after its argument, or to the heap's end when
/// there is none. Its argument is a line boundary, except that collecting
/// before every allocation passes a limit inside a line, which this rounds
/// up to the next.
LirFunction _hole({required bool everyAllocation, required bool compact}) {
  final f = WordBuilder(_nextHole);
  final entry = f.block(1);
  final heap = entry.add(DataAddress(heapState));
  final start = entry.add(LoadWord(heap, .word, _start));
  final end = entry.add(LoadWord(heap, .word, _end));
  final from = entry.parameters.single;
  final line = compact ? 8 * _granule : _granule;
  final at = everyAllocation ? entry.offset(from, line - 1) : from;
  final (b, cursor, limit) = _emptyRun(
    f,
    entry,
    start,
    end,
    at,
    packed: !compact,
  );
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
  ValueId at, {
  bool packed = true,
  ValueId? upper,
}) {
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
  final width = packed ? _granule : 8 * _granule;
  final i = entry.add(
    UnsignedDivideI64(entry.distance(start, at), entry.number(width)),
  );
  final keep = packed ? entry.add(LoadWord(stop, .byte, 7)) : entry.number(0);
  // A free bit followed by a busy bit ends both scans, even at capacity.
  entry.add(StoreWord(stop, entry.number(127), .byte, 7));
  final index = packed
      ? entry.scaled(entry.add(UnsignedDivideI64(i, entry.number(64))), 8)
      : i;
  final base = entry.add(SubI64(lines, index));
  final offset = packed
      ? entry.add(SubProductI64(i, index, entry.number(8)))
      : null;
  final scan = f.block(packed ? 2 : 1), next = f.block(), free = f.block();
  entry.end = Jump(scan.edge([base, ?offset]));
  final ptr = scan.parameters.first;
  final word = scan.add(LoadWord(ptr, .word));
  final occupiedStarts = _occupiedStarts(scan, word, upper);
  final holes = scan.add(SubI64(scan.number(-1), occupiedStarts));
  final bits = packed
      ? scan.add(ShiftLeftI64(holes, scan.parameters.last))
      : holes;
  scan.end = Branch(bits, free.edge(), next.edge());
  next.end = Jump(
    scan.edge([next.offset(ptr, -8), if (packed) next.number(0)]),
  );
  final count = free.add(CountZerosI64(bits));
  final bit = packed ? free.add(AddI64(scan.parameters.last, count)) : count;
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

ValueId _occupiedStarts(WordBlock scan, ValueId word, ValueId? upper) {
  if (upper == null) return word;
  // A run of two lines can start where neither bit is set. Keep
  // both boundary bits eligible without consulting a second word.
  final adjacent = scan.add(
    UnsignedDivideI64(
      scan.add(ShiftLeftI64(word, scan.number(2))),
      scan.number(2),
    ),
  );
  final blocked = scan.add(OrI64(word, adjacent));
  return scan.add(SelectI64(upper, word, blocked));
}
