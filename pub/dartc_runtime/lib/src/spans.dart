part of '../dartc_runtime.dart';

extension on WordBlock {
  /// Where the chunk of pages that has [address] begins.
  ValueId start(ValueId address) => add(AndI64(address, number(-_chunk)));

  /// The address whose mark is the one numbered [bit] in the [word] of marks.
  ValueId granule(ValueId start, ValueId lines, ValueId word, ValueId bit) =>
      advance(start, advance(bit, distance(word, lines), 8), _granule);

  /// How many zeros follow the lowest one in [word].
  ValueId zerosBelow(ValueId word) {
    final lowest = add(AndI64(word, distance(word, number(0))));
    return distance(add(CountZerosI64(lowest)), number(63));
  }

  /// The clear marks of [word] from which on as many are clear as the sum of
  /// [shifts] and one more. The word after it has the marks [next].
  ValueId room(ValueId word, ValueId next, List<ValueId> shifts) {
    final all = number(-1);
    var room = add(SubI64(all, word)), following = add(SubI64(all, next));
    for (final shift in shifts) {
      final carried = add(
        ShiftRightByI64(following, distance(shift, number(0)), signed: false),
      );
      final shifted = add(ShiftLeftI64(room, shift));
      room = add(AndI64(room, add(OrI64(shifted, carried))));
      following = add(AndI64(following, add(ShiftLeftI64(following, shift))));
    }
    return room;
  }

  /// Makes the span from [lo] to [hi] the grant.
  void renew(ValueId heap, ValueId lo, ValueId hi) {
    grant(heap, lo);
    charge(heap, lo, hi);
    add(StoreWord(heap, hi, .word, _limit));
  }

  void charge(ValueId heap, ValueId lo, ValueId hi) {
    final spent = add(LoadWord(heap, .word, _spent));
    add(StoreWord(heap, add(AddI64(spent, distance(lo, hi))), .word, _spent));
  }

  // Each row divides one power-of-two interval into 64 equal bins.
  ValueId bucket(ValueId bytes) {
    final zeros = add(CountZerosI64(bytes));
    final high = add(ShiftLeftI64(bytes, zeros));
    final leading = add(UnsignedDivideI64(high, number(1 << 57)));
    // The highest bit of a size is the 64th of the leading seven.
    final row = add(SubI64(number(63 - _wideBits - 1), zeros));
    return advance(leading, row, 64);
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
  final least = bucket.larger(n, bucket.number(_wide));
  bucket.end = Jump(seek.edge([bucket.bucket(least)]));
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

/// Puts what lies between two addresses into the index if it is a wide span.
/// In a bin skip each group of equal sizes through the third word of its
/// first span.
LirFunction _insert() {
  final f = WordBuilder(_keepSpan);
  final entry = f.block(2), save = f.block(), done = f.block();
  final [begin, stop] = entry.parameters;
  final length = entry.distance(begin, stop);
  done.end = Return(done.number(0));
  entry.end = Branch(
    entry.add(SignedLessI64(length, entry.number(_wide))),
    done.edge(),
    save.edge(),
  );
  final heap = save.add(DataAddress(heapState));
  final index = save.offset(save.add(LoadWord(heap, .word, _start)), _reserve);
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
  final place = f.block(1);
  insert.end = Jump(group.edge([slot, old]));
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
  place.add(StoreWord(begin, run, .word));
  place.add(StoreWord(link, begin, .word));
  place.end = Jump(done.edge());
  return f.finish();
}

/// Indexes the wide spans after a collection. Each covers a whole word of
/// marks, so a look at the words finds them all. What follows the last mark
/// becomes the grant, however little it is, where growth can extend it in
/// place. No other span reaches into it.
LirFunction _gather(PageServices pages) {
  final f = WordBuilder(_gatherSpans);
  final entry = f.block(1), next = f.block(1), read = f.block();
  final gives = entry.parameters.single;
  final busy = f.block(), free = f.block(), more = f.block(1);
  final test = f.block(), closed = f.block(), full = f.block();
  final done = f.block(1);
  final heap = entry.add(DataAddress(heapState));
  final start = entry.add(LoadWord(heap, .word, _start));
  final end = entry.add(LoadWord(heap, .word, _end));
  final lines = entry.offset(start, _work - 8);
  final stop = entry.add(
    SubI64(lines, entry.shiftedRight(entry.distance(start, end), 6)),
  );
  entry.end = Jump(next.edge([lines]));

  final at = next.parameters.single;
  next.end = Branch(
    next.add(SignedLessI64(stop, at)),
    read.edge(),
    full.edge(),
  );
  final last = full.zerosBelow(full.add(LoadWord(stop, .word, 8)));
  full.end = Jump(
    done.edge([full.add(SubProductI64(end, last, full.number(_granule)))]),
  );
  final word = read.add(LoadWord(at, .word));
  read.end = Branch(word, busy.edge(), free.edge());
  final inside = busy.offset(word, -_wideMark);
  final covered = busy.add(
    UnsignedLessI64(inside, busy.number(_wideMark ~/ 2)),
  );
  final passed = busy.add(SelectI64(covered, inside, busy.number(1)));
  busy.end = Jump(
    next.edge([busy.add(SubProductI64(at, passed, busy.number(8)))]),
  );

  // The span begins after the last mark of the word before.
  final before = free.add(
    SelectI64(
      free.distance(at, lines),
      free.add(LoadWord(at, .word, 8)),
      free.number(1),
    ),
  );
  final p = free.granule(
    start,
    lines,
    at,
    free.add(SubI64(free.number(0), free.zerosBelow(before))),
  );
  free.end = Jump(more.edge([free.offset(at, -8)]));
  final to = more.parameters.single;
  more.end = Branch(
    more.add(SignedLessI64(stop, to)),
    test.edge(),
    done.edge([p]),
  );
  final following = test.add(LoadWord(to, .word));
  test.end = Branch(following, closed.edge(), more.edge([test.offset(to, -8)]));
  final q = closed.granule(
    start,
    lines,
    to,
    closed.add(CountZerosI64(following)),
  );
  closed.call(_keepSpan, [p, q]);
  final give = f.block();
  // The links of the index are at the start of a span. A chunk is a multiple of
  // the pages of every system.
  final from = closed.start(closed.offset(p, _chunk + 23));
  final bytes = closed.distance(from, closed.start(q));
  final some = closed.add(SignedLessI64(closed.number(0), bytes));
  closed.end = Branch(
    closed.add(SelectI64(some, gives, closed.number(0))),
    give.edge(),
    next.edge([to]),
  );
  _discard(give, pages, from, bytes);
  give.end = Jump(next.edge([to]));

  final tail = done.parameters.single;
  // The arena ends sooner if there is nothing where the program does without.
  final size = done.distance(start, end);
  final idle = done.add(LoadWord(heap, .word, _idle));
  final used = done.larger(
    done.chunks(done.distance(start, tail)),
    done.distance(idle, size),
  );
  final least = done.add(AddI64(start, used));
  done.renew(heap, tail, least);
  done.add(StoreWord(heap, tail, .word, _tail));
  final ended = f.block(), shorter = f.block();
  final less = done.distance(used, size);
  done.end = Branch(less, shorter.edge(), ended.edge());
  shorter.add(StoreWord(heap, shorter.distance(less, idle), .word, _idle));
  shorter.add(StoreWord(heap, least, .word, _end));
  _discard(shorter, pages, least, less);
  shorter.end = Jump(ended.edge());
  ended.end = Return(ended.number(0));
  return f.finish();
}

/// Takes the memory of whole pages. They hold zeros when they are used again.
void _discard(WordBlock b, PageServices pages, ValueId from, ValueId bytes) {
  if (pages.discard case final discard?) {
    b.call(discard, [from, bytes, b.number(4)]); // MADV_DONTNEED
  } else {
    _mapPages(b, pages, bytes, at: from);
  }
}

/// Finds room for an object of [n] bytes, or gives zero.
///
/// Small objects go into the narrow spans, one after the other as the marks
/// tell them, and only then into the wide ones, which large objects need. The
/// search does not touch a span before the object that it finds it for. What
/// is left of a narrow span stays unused until the next collection.
final class _Refill() {
  final f = WordBuilder(_reuse);
  late final ValueId heap, n, start, tail;

  LirFunction build() {
    final entry = f.block(1);
    final narrow = f.block(1), wide = f.block();
    n = entry.parameters.single;
    heap = entry.add(DataAddress(heapState));
    start = entry.add(LoadWord(heap, .word, _start));
    tail = entry.add(LoadWord(heap, .word, _tail));
    final cursor = entry.add(LoadWord(heap, .word, _cursor));
    final limit = entry.add(LoadWord(heap, .word, _limit));
    final at = entry.add(LoadWord(heap, .word, _scan));
    entry.end = Branch(
      entry.add(SignedLessI64(n, entry.number(_wide))),
      narrow.edge([at]),
      wide.edge(),
    );
    _narrow(narrow, wide, cursor, limit);
    _wideSpan(wide, cursor, limit);
    return f.finish();
  }

  void _narrow(
    WordBlock narrow,
    WordBlock wide,
    ValueId cursor,
    ValueId limit,
  ) {
    final find = f.block(), skip = f.block(), tight = f.block();
    final fits = f.block(), other = f.block(), over = f.block();
    final at = narrow.parameters.single;
    narrow.end = Branch(
      narrow.add(SignedLessI64(at, tail)),
      find.edge(),
      over.edge(),
    );
    over.add(StoreWord(heap, tail, .word, _scan));
    over.end = Jump(wide.edge());
    final (read, p, q) = _nextRun(find, at, over.edge());
    final size = read.distance(p, q);
    read.end = Branch(
      read.add(
        UnsignedLessI64(
          read.distance(n, size),
          read.distance(n, read.number(_wide)),
        ),
      ),
      fits.edge(),
      other.edge(),
    );
    // Smaller objects can still use what is too short for this one, which any
    // wide span has room for.
    other.end = Branch(
      other.add(SignedLessI64(size, n)),
      tight.edge(),
      skip.edge(),
    );
    skip.end = Jump(narrow.edge([q]));
    tight.add(StoreWord(heap, p, .word, _scan));
    tight.end = Branch(
      tight.add(LoadWord(heap, .word, _top)),
      wide.edge(),
      skip.edge(),
    );
    fits.add(StoreWord(heap, q, .word, _scan));
    fits.charge(heap, limit, cursor);
    _grantRest(fits, p, q);
  }

  /// The first span from [at] on in which an object of [n] bytes, or of a line
  /// if that is less, has room in the marks. Then come its two ends. An array
  /// can give back its marks, so the last of them can be gone, and only the
  /// tail ends the span.
  (WordBlock, ValueId, ValueId) _nextRun(WordBlock b, ValueId at, Edge none) {
    final word = f.block(2), read = f.block(), hit = f.block();
    final next = f.block(), wide = f.block(), free = f.block();
    final more = f.block(1), begin = f.block(), done = f.block(1);
    final later = f.block();
    final lines = b.offset(start, _work - 8);
    // The last mark can lie within a word.
    final length = b.offset(b.distance(start, tail), 64 * _granule - 1);
    final stop = b.add(SubI64(lines, b.scaled(b.shiftedRight(length, 9), 8)));
    final index = b.shiftedRight(b.distance(start, at), 3);
    // Room for eight granules begins where one, two and four shifts together
    // leave a mark of it. The object can do with fewer.
    final beyond = b.offset(
      b.shiftedRight(b.smaller(n, b.number(_line)), 3),
      -2,
    );
    final second = b.smaller(beyond, b.number(2));
    final third = b.add(SubI64(beyond, second));
    b.end = Jump(
      word.edge([
        b.add(SubProductI64(lines, b.shiftedRight(index, 6), b.number(8))),
        b.add(ShiftRightByI64(b.number(-1), index, signed: false)),
      ]),
    );

    final [ptr, mask] = word.parameters;
    word.end = Branch(word.add(SignedLessI64(stop, ptr)), read.edge(), none);
    final marks = read.add(LoadWord(ptr, .word)), all = read.number(-1);
    final room = read.room(marks, read.add(LoadWord(ptr, .word, -8)), [
      read.number(1),
      second,
      third,
    ]);
    final starts = read.add(AndI64(room, mask));
    read.end = Branch(starts, hit.edge(), next.edge());
    next.end = Jump(word.edge([next.offset(ptr, -8), all]));
    final inside = hit.offset(marks, -_wideMark);
    hit.end = Branch(
      hit.add(UnsignedLessI64(inside, hit.number(_wideMark ~/ 2))),
      wide.edge(),
      free.edge(),
    );
    wide.end = Jump(
      word.edge([wide.add(SubProductI64(ptr, inside, wide.number(8))), all]),
    );

    final first = free.add(CountZerosI64(starts));
    final p = free.granule(start, lines, ptr, first);
    final rest = free.add(ShiftLeftI64(marks, first));
    final last = free.add(AddI64(first, free.add(CountZerosI64(rest))));
    free.end = Branch(free.add(SignedLessI64(p, tail)), begin.edge(), none);
    begin.end = Branch(
      rest,
      done.edge([begin.granule(start, lines, ptr, last)]),
      more.edge([begin.offset(ptr, -8)]),
    );
    final to = more.parameters.single;
    more.end = Branch(
      more.add(SignedLessI64(stop, to)),
      later.edge(),
      done.edge([tail]),
    );
    final occupied = later.add(LoadWord(to, .word));
    later.end = Branch(
      occupied,
      done.edge([
        later.granule(start, lines, to, later.add(CountZerosI64(occupied))),
      ]),
      more.edge([later.offset(to, -8)]),
    );
    return (done, p, done.parameters.single);
  }

  void _wideSpan(WordBlock entry, ValueId cursor, ValueId limit) {
    final miss = f.block(), found = f.block(2);
    final keep = f.block(), replace = f.block();
    final leave = f.block(), none = f.block(), wide = f.block();
    final end = entry.add(LoadWord(heap, .word, _end));
    // What may still be used before the next collection.
    final left = entry.add(
      SubI64(
        entry.distance(start, end),
        entry.add(
          AddI64(
            entry.add(
              AddI64(
                entry.add(LoadWord(heap, .word, _old)),
                entry.add(LoadWord(heap, .word, _idle)),
              ),
            ),
            entry.add(
              SubI64(
                entry.add(LoadWord(heap, .word, _spent)),
                entry.distance(cursor, limit),
              ),
            ),
          ),
        ),
      ),
    );
    entry.end = Branch(
      entry.add(SignedLessI64(entry.number(0), left)),
      wide.edge(),
      miss.edge(),
    );
    final index = wide.offset(start, _reserve);
    _takeSpan(f, wide, heap, index, n, miss.edge(), found);

    // Once no narrow span is left, small objects may break up a wide one. The
    // rest of it goes back otherwise, unless it is narrow. Then the larger of
    // it and what is left of the grant serves the next small objects.
    final [lo, hi] = found.parameters;
    final after = found.add(AddI64(lo, n)), wideSize = found.number(_wide);
    final rest = found.distance(after, hi);
    final more = found.add(SignedLessI64(found.distance(cursor, limit), rest));
    final over = found.add(
      SignedLessI64(
        found.number(-1),
        found.distance(tail, found.add(LoadWord(heap, .word, _scan))),
      ),
    );
    final small = found.add(
      SelectI64(found.add(SignedLessI64(n, wideSize)), over, found.number(0)),
    );
    final isNarrow = found.add(SignedLessI64(rest, wideSize));
    found.end = Branch(
      found.add(SelectI64(isNarrow, more, small)),
      replace.edge(),
      keep.edge(),
    );
    keep.charge(heap, lo, after);
    keep.call(_keepSpan, [after, hi]);
    keep.end = Return(lo);
    replace.charge(heap, limit, cursor);
    final cut = replace.smaller(
      hi,
      replace.add(
        AddI64(
          lo,
          replace.larger(n, replace.add(AndI64(left, replace.number(-8)))),
        ),
      ),
    );
    replace.call(_keepSpan, [cut, hi]);
    _grantRest(replace, lo, cut);

    // Growth extends the grant, so that has to end where the arena does.
    miss.end = Branch(
      miss.add(EqualI64(limit, end)),
      none.edge(),
      leave.edge(),
    );
    leave.charge(heap, limit, cursor);
    leave.call(_keepSpan, [cursor, limit]);
    leave.renew(heap, end, end);
    leave.end = Jump(none.edge());
    none.end = Return(none.number(0));
  }

  /// Puts the object at [lo] and makes the rest up to [hi] the grant.
  void _grantRest(WordBlock b, ValueId lo, ValueId hi) {
    b.renew(heap, lo, hi);
    b.add(StoreWord(heap, b.add(AddI64(lo, n)), .word, _cursor));
    b.end = Return(lo);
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
