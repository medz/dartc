part of '../dartc_runtime.dart';

extension on WordBlock {
  /// The word with each bit of [word] turned over. A shift takes its lowest
  /// bits for 63 less those of [word].
  ValueId turned(ValueId word) => add(XorI64(word, number(-1)));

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
    var room = turned(word), following = turned(next);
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

  /// Makes the span from [lo] to [hi] the grant, of which what is before
  /// [cursor] is taken. [rest] has the ends of what the last one still had.
  void renew(
    ValueId heap,
    ValueId lo,
    ValueId hi, {
    ValueId? cursor,
    (ValueId, ValueId)? rest,
  }) {
    grant(heap, cursor ?? lo);
    charge(heap, switch (rest) {
      (final left, final limit) => sum(lo, distance(left, limit)),
      null => lo,
    }, hi);
    add(StoreWord(heap, hi, .word, _limit));
  }

  void charge(ValueId heap, ValueId lo, ValueId hi) {
    final spent = add(LoadWord(heap, .word, _spent));
    add(StoreWord(heap, sum(spent, distance(lo, hi)), .word, _spent));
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
  ValueId bit(ValueId ordinal) => add(ShiftLeftI64(number(1), turned(ordinal)));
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
  final row = select.sum(initial, select.add(CountZerosI64(rows)));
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
  final bin = first.sum(lower, first.add(CountZerosI64(available)));
  final slot = first.head(index, bin);
  final run = first.add(LoadWord(slot, .word));
  final end = first.add(LoadWord(run, .word, 8));
  first.end = Branch(
    first.less(first.distance(run, end), n),
    seek.edge([first.offset(bin, 1)]),
    pop.edge(),
  );
  final next = pop.add(LoadWord(run, .word));
  pop.write(slot, 0, next);
  // The same run leaves the bin whether it still has a successor,
  // empties its bin or empties the whole row. Transfer its two bounds once.
  final clear = f.block(), last = f.block(), claim = f.block();
  final take = claim.edge();
  pop.end = Branch(next, take, clear.edge());
  final rest = clear.add(SubI64(bits, clear.bit(bin)));
  clear.write(mask, 0, rest);
  clear.end = Branch(rest, take, last.edge());
  last.write(heap, _top, last.add(SubI64(top, last.bit(row))));
  last.end = Jump(take);
  claim.end = Jump(found.edge([run, end]));
}

/// Puts what lies between two addresses into the index if it is a wide span, or
/// before the other spans in chunks while new objects go there.
/// In a bin skip each group of equal sizes through the third word of its
/// first span.
LirFunction _insert({required bool moves}) {
  final f = WordBuilder(_keepSpan);
  final entry = f.block(2), save = f.block(), done = f.block();
  final [begin, stop] = entry.parameters;
  final length = entry.distance(begin, stop);
  done.end = Return(done.number(0));
  entry.end = Branch(
    entry.less(length, entry.number(_wide)),
    done.edge(),
    save.edge(),
  );
  final heap = save.add(DataAddress(heapState));
  save.write(begin, 8, stop);
  final sort = moves ? f.block() : save;
  if (moves) {
    final young = f.block();
    save.end = Branch(save.read(heap, _mode), young.edge(), sort.edge());
    young.write(begin, 0, young.read(heap, _spans));
    young.write(heap, _spans, begin);
    young.end = Jump(done.edge());
  }
  final index = sort.offset(sort.read(heap, _start), _reserve);
  final bin = sort.bucket(length);
  final slot = sort.head(index, bin);
  final mark = f.block(), insert = f.block();
  final old = sort.add(LoadWord(slot, .word));
  sort.end = Branch(old, insert.edge(), mark.edge());
  final row = mark.rowOf(bin);
  final mask = mark.advance(index, row, 8);
  final bits = mark.add(LoadWord(mask, .word));
  mark.write(mask, 0, mark.add(OrI64(bits, mark.bit(bin))));
  final top = mark.add(LoadWord(heap, .word, _top));
  mark.write(heap, _top, mark.add(OrI64(top, mark.bit(row))));
  mark.end = Jump(insert.edge());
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
    compare.less(length, size),
    skip.edge(),
    place.edge([last]),
  );
  skip.end = Jump(group.edge([tail, skip.add(LoadWord(tail, .word))]));
  place.write(begin, 16, place.parameters.single);
  place.write(begin, 0, run);
  place.write(link, 0, begin);
  place.end = Jump(done.edge());
  return f.finish();
}

/// Indexes each wide span between two addresses that begin a word of marks, and
/// goes to [done] with where the last object ends before the second one. The
/// first one is [start] unless [from] is another. A span covers a whole word, so
/// a look at the words finds them all. If [gives] is not zero, the system gets
/// the pages in them back.
void _walkFree(
  WordBuilder f,
  WordBlock entry,
  PageServices pages, {
  required ValueId start,
  ValueId? from,
  required ValueId end,
  required ValueId gives,
  required WordBlock done,
}) {
  final next = f.block(1), read = f.block();
  final busy = f.block(), free = f.block(), more = f.block(1);
  final test = f.block(), closed = f.block(), full = f.block();
  final lines = entry.offset(start, _work - 8);
  ValueId line(ValueId address) => entry.add(
    SubI64(lines, entry.shiftedRight(entry.distance(start, address), 6)),
  );
  final first = from == null ? lines : line(from), stop = line(end);
  entry.end = Jump(next.edge([first]));

  final at = next.parameters.single;
  next.end = Branch(next.less(stop, at), read.edge(), full.edge());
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
      free.distance(at, first),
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
  more.end = Branch(more.less(stop, to), test.edge(), done.edge([p]));
  final following = test.add(LoadWord(to, .word));
  test.end = Branch(following, closed.edge(), more.edge([test.offset(to, -8)]));
  final q = closed.granule(
    start,
    lines,
    to,
    closed.add(CountZerosI64(following)),
  );
  closed.call(_keepSpan, [p, q]);
  _giveSpan(f, closed, pages, gives, p, q, next.edge([to]));
}

/// Finds room for an object of [n] bytes, or gives zero.
///
/// Small objects go into the narrow spans, one after the other as the marks
/// tell them, and only then into the wide ones, which large objects need. The
/// search does not touch a span before the object that it finds it for. What
/// is left of a narrow span stays unused until the next collection.
final class _Refill({required final bool moves}) {
  final f = WordBuilder(_reuse);
  late final ValueId heap, n, start, tail, cursor, limit;

  /// Gives the rest of the grant back and makes a span the next one. The
  /// parameters are its ends, where the object ends in it, and what to return.
  late final WordBlock grant;

  LirFunction build() {
    var entry = f.block(1);
    final narrow = f.block(1), wide = f.block();
    n = entry.parameters.single;
    heap = entry.add(DataAddress(heapState));
    grant = f.block(4);
    if (moves) entry = _chunkSpan(entry);
    start = entry.add(LoadWord(heap, .word, _start));
    tail = entry.add(LoadWord(heap, .word, moves ? _lastMark : _tail));
    cursor = entry.add(LoadWord(heap, .word, _cursor));
    limit = entry.add(LoadWord(heap, .word, _limit));
    final at = entry.add(LoadWord(heap, .word, _scan));
    entry.end = Branch(
      entry.less(n, entry.number(_wide)),
      narrow.edge([at]),
      wide.edge(),
    );
    _narrow(narrow, wide);
    _wideSpan(wide);
    final [lo, hi, after, result] = grant.parameters;
    grant.renew(heap, lo, hi, cursor: after, rest: (cursor, limit));
    grant.end = Return(result);
    return f.finish();
  }

  /// Goes on in the block that this gives if the grant in use is not in a chunk.
  /// Objects in chunks are small. What is left of a span there waits for the
  /// next collection.
  WordBlock _chunkSpan(WordBlock entry) {
    final chunk = f.block(1), old = f.block();
    entry.end = Branch(
      entry.read(heap, _mode),
      chunk.edge([entry.read(heap, _spans)]),
      old.edge(),
    );
    final span = chunk.parameters.single, some = f.block(), fits = f.block();
    final none = f.block();
    none.end = Return(none.number(0));
    chunk.end = Branch(span, some.edge(), none.edge());
    final following = some.read(span, 0), stop = some.read(span, 8);
    final first = some.sum(span, n);
    some.end = Branch(
      some.less(stop, first),
      chunk.edge([following]),
      fits.edge(),
    );
    fits.write(heap, _spans, following);
    fits.renew(
      heap,
      span,
      stop,
      cursor: first,
      rest: (fits.read(heap, _cursor), fits.read(heap, _limit)),
    );
    fits.end = Return(span);
    return old;
  }

  void _narrow(WordBlock narrow, WordBlock wide) {
    final find = f.block(), skip = f.block(), tight = f.block();
    final fits = f.block(), other = f.block(), over = f.block();
    final at = narrow.parameters.single;
    narrow.end = Branch(narrow.less(at, tail), find.edge(), over.edge());
    over.write(heap, _scan, tail);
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
    other.end = Branch(other.less(size, n), tight.edge(), skip.edge());
    skip.end = Jump(narrow.edge([q]));
    tight.write(heap, _scan, p);
    tight.end = Branch(
      tight.add(LoadWord(heap, .word, _top)),
      wide.edge(),
      skip.edge(),
    );
    fits.write(heap, _scan, q);
    fits.end = Jump(grant.edge([p, q, fits.sum(p, n), p]));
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
    word.end = Branch(word.less(stop, ptr), read.edge(), none);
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
    final last = free.sum(first, free.add(CountZerosI64(rest)));
    free.end = Branch(free.less(p, tail), begin.edge(), none);
    begin.end = Branch(
      rest,
      done.edge([begin.granule(start, lines, ptr, last)]),
      more.edge([begin.offset(ptr, -8)]),
    );
    final to = more.parameters.single;
    more.end = Branch(more.less(stop, to), later.edge(), done.edge([tail]));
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

  void _wideSpan(WordBlock entry) {
    final miss = f.block(), found = f.block(2);
    final keep = f.block(), replace = f.block();
    final leave = f.block(), none = f.block(), wide = f.block();
    final end = entry.add(LoadWord(heap, .word, _end));
    // What may still be used before the next collection.
    final left = entry.unspent(heap, start, end, cursor, limit);
    entry.end = Branch(
      entry.less(entry.number(0), left),
      wide.edge(),
      miss.edge(),
    );
    final index = wide.offset(start, _reserve);
    _takeSpan(f, wide, heap, index, n, miss.edge(), found);

    // Once no narrow span is left, small objects may break up a wide one. The
    // rest of it goes back otherwise, unless it is narrow. Then the larger of
    // it and what is left of the grant serves the next small objects.
    final [lo, hi] = found.parameters;
    final after = found.sum(lo, n), wideSize = found.number(_wide);
    final rest = found.distance(after, hi);
    final more = found.less(found.distance(cursor, limit), rest);
    final over = found.less(
      found.number(-1),
      found.distance(tail, found.add(LoadWord(heap, .word, _scan))),
    );
    final small = found.add(
      SelectI64(found.less(n, wideSize), over, found.number(0)),
    );
    final isNarrow = found.less(rest, wideSize);
    found.end = Branch(
      found.add(SelectI64(isNarrow, more, small)),
      replace.edge(),
      keep.edge(),
    );
    keep.charge(heap, lo, after);
    keep.call(_keepSpan, [after, hi]);
    keep.end = Return(lo);
    final most = replace.larger(
      n,
      replace.add(AndI64(left, replace.number(-8))),
    );
    final cut = replace.smaller(hi, replace.sum(lo, most));
    replace.call(_keepSpan, [cut, hi]);
    replace.end = Jump(grant.edge([lo, cut, after, lo]));

    // Growth extends the grant, so that has to end where the arena does.
    miss.end = Branch(
      miss.add(EqualI64(limit, end)),
      none.edge(),
      leave.edge(),
    );
    leave.call(_keepSpan, [cursor, limit]);
    leave.end = Jump(grant.edge([end, end, end, leave.number(0)]));
    none.end = Return(none.number(0));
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
  b.write(heap, _limit, limit);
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
  final starts = scan.turned(busy);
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
  final bit = free.sum(scan.parameters.last, count);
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
  final last = b.sum(b.parameters.first, endCount);
  b.add(StoreWord(stop, keep, .byte, 7));
  final cursor = b.advance(start, first, _granule);
  final to = b.advance(start, last, _granule);
  return (b, cursor, b.smaller(end, to));
}
