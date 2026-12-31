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
    final spent = add(LoadWord(heap, .word, heapSpent));
    add(StoreWord(heap, sum(spent, distance(lo, hi)), .word, heapSpent));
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
  ValueId head(HeapSpace space, ValueId index, ValueId bin) =>
      advance(offset(index, space._rows * 8), bin, 8);
  ValueId bit(ValueId ordinal) => add(ShiftLeftI64(number(1), turned(ordinal)));
}

/// The largest span heads each bin. At most the first bin can be too short.
void _takeSpan(
  WordBuilder f,
  HeapSpace space,
  WordBlock entry,
  ValueId heap,
  ValueId index,
  ValueId n,
  Edge miss,
  WordBlock found,
) {
  final bucket = f.block(), seek = f.block(1), select = f.block();
  final first = f.block(), pop = f.block();
  final top = entry.read(heap, _top);
  entry.fork(top, bucket.edge(), miss);
  final least = bucket.larger(n, bucket.number(_wide));
  bucket.jump(seek, [bucket.bucket(least)]);
  final from = seek.parameters.single;
  final initial = seek.rowOf(from);
  final rows = seek.shiftedLeft(top, initial);
  seek.fork(rows, select.edge(), miss);
  final row = select.sum(initial, select.add(CountZerosI64(rows)));
  final mask = select.advance(index, row, 8);
  final bits = select.read(mask, 0);
  final base = select.scaled(row, 64);
  final lower = select.larger(base, from);
  final available = select.shiftedLeft(bits, lower);
  select.fork(available, first.edge(), seek.edge([select.offset(base, 64)]));
  final bin = first.sum(lower, first.add(CountZerosI64(available)));
  final slot = first.head(space, index, bin);
  final run = first.read(slot, 0);
  final end = first.read(run, 8);
  first.fork(
    first.less(first.distance(run, end), n),
    seek.edge([first.offset(bin, 1)]),
    pop.edge(),
  );
  final next = pop.read(run, 0);
  pop.write(slot, 0, next);
  // The same run leaves the bin whether it still has a successor,
  // empties its bin or empties the whole row. Transfer its two bounds once.
  final clear = f.block(), last = f.block(), claim = f.block();
  final take = claim.edge();
  pop.fork(next, take, clear.edge());
  final rest = clear.minus(bits, clear.bit(bin));
  clear.write(mask, 0, rest);
  clear.fork(rest, take, last.edge());
  last.write(heap, _top, last.minus(top, last.bit(row)));
  last.end = Jump(take);
  claim.jump(found, [run, end]);
}

/// Puts what lies between two addresses into the index if it is a wide span, or
/// before the other spans in chunks while new objects go there.
/// In a bin skip each group of equal sizes through the third word of its
/// first span.
LirFunction _insert(HeapSpace space, {required bool moves}) {
  final f = WordBuilder(_keepSpan);
  var entry = f.block(2);
  final save = f.block(), done = f.block();
  final [begin, stop] = entry.parameters;
  final length = entry.distance(begin, stop);
  if (stressesCollector) {
    final state = entry.data(heapState);
    // What a larger arena added is still zero, and an array may count on it.
    final most = entry.choose(
      moves ? entry.read(state, heapMode) : entry.number(0),
      stop,
      entry.smaller(
        entry.smaller(stop, entry.offset(begin, _wide)),
        entry.read(state, _added),
      ),
    );
    entry = _spoil(f, entry, begin, most);
  }
  done.end = Return(done.number(0));
  entry.branch(entry.less(length, entry.number(_wide)), done, save);
  final heap = save.data(heapState);
  save.write(begin, 8, stop);
  final sort = moves ? f.block() : save;
  if (moves) {
    final young = f.block();
    save.branch(save.read(heap, heapMode), young, sort);
    young.write(begin, 0, young.read(heap, _spans));
    young.write(heap, _spans, begin);
    young.jump(done);
  }
  final index = sort.offset(sort.read(heap, _start), space.objects);
  final bin = sort.bucket(length);
  final slot = sort.head(space, index, bin);
  final mark = f.block(), insert = f.block();
  final old = sort.read(slot, 0);
  sort.branch(old, insert, mark);
  final row = mark.rowOf(bin);
  final mask = mark.advance(index, row, 8);
  final bits = mark.read(mask, 0);
  mark.write(mask, 0, mark.either(bits, mark.bit(bin)));
  final top = mark.read(heap, _top);
  mark.write(heap, _top, mark.either(top, mark.bit(row)));
  mark.jump(insert);
  final group = f.block(2), compare = f.block(), skip = f.block();
  final place = f.block(1);
  insert.jump(group, [slot, old]);
  final [link, run] = group.parameters;
  group.fork(run, compare.edge(), place.edge([begin]));
  final size = compare.distance(run, compare.read(run, 8));
  final tail = compare.read(run, 16);
  final last = compare.choose(compare.equal(size, length), tail, begin);
  compare.fork(compare.less(length, size), skip.edge(), place.edge([last]));
  skip.jump(group, [tail, skip.read(tail, 0)]);
  place.write(begin, 16, place.parameters.single);
  place.write(begin, 0, run);
  place.write(link, 0, begin);
  place.jump(done);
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
  PageServices pages,
  HeapSpace space, {
  required ValueId start,
  ValueId? from,
  required ValueId end,
  required ValueId gives,
  required WordBlock done,
}) {
  final next = f.block(1), read = f.block();
  final busy = f.block(), free = f.block(), more = f.block(1);
  final test = f.block(), closed = f.block(), full = f.block();
  final lines = entry.offset(start, space.workStart - 8);
  ValueId line(ValueId address) =>
      entry.minus(lines, entry.shiftedRight(entry.distance(start, address), 6));
  final first = from == null ? lines : line(from), stop = line(end);
  entry.jump(next, [first]);

  final at = next.parameters.single;
  next.branch(next.less(stop, at), read, full);
  final last = full.zerosBelow(full.read(stop, 8));
  full.jump(done, [full.minusProduct(end, last, full.number(_granule))]);
  final word = read.read(at, 0);
  read.branch(word, busy, free);
  final inside = busy.offset(word, -_wideMark);
  final covered = busy.below(inside, busy.number(_wideMark ~/ 2));
  final passed = busy.choose(covered, inside, busy.number(1));
  busy.jump(next, [busy.minusProduct(at, passed, busy.number(8))]);

  // The span begins after the last mark of the word before.
  final before = free.choose(
    free.distance(at, first),
    free.read(at, 8),
    free.number(1),
  );
  final p = free.granule(
    start,
    lines,
    at,
    free.minus(free.number(0), free.zerosBelow(before)),
  );
  free.jump(more, [free.offset(at, -8)]);
  final to = more.parameters.single;
  more.fork(more.less(stop, to), test.edge(), done.edge([p]));
  final following = test.read(to, 0);
  test.fork(following, closed.edge(), more.edge([test.offset(to, -8)]));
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
final class _Refill(final HeapSpace space, {required final bool moves}) {
  final f = WordBuilder(_reuse);
  late final ValueId heap, n, start, tail, cursor, limit;

  /// Gives the rest of the grant back and makes a span the next one. The
  /// parameters are its ends, where the object ends in it, and what to return.
  late final WordBlock grant;

  LirFunction build() {
    var entry = f.block(1);
    final narrow = f.block(1), wide = f.block();
    n = entry.parameters.single;
    heap = entry.data(heapState);
    grant = f.block(4);
    if (moves) entry = _chunkSpan(entry);
    start = entry.read(heap, _start);
    tail = entry.read(heap, moves ? _lastMark : _tail);
    cursor = entry.read(heap, _cursor);
    limit = entry.read(heap, _limit);
    final at = entry.read(heap, _scan);
    entry.fork(
      entry.less(n, entry.number(_wide)),
      narrow.edge([at]),
      wide.edge(),
    );
    _narrow(narrow, wide);
    _wideSpan(wide);
    final [lo, hi, after, result] = grant.parameters;
    grant.renew(heap, lo, hi, cursor: after, rest: (cursor, limit));
    if (stressesCollector && moves) {
      // Without chunks, new objects get little at once here too.
      final little = grant.smaller(hi, grant.offset(after, _stressSlack));
      final chunks = grant.read(heap, heapChunks);
      grant.write(heap, _limit, grant.choose(chunks, hi, little));
    }
    grant.end = Return(result);
    return f.finish();
  }

  /// Goes on in the block that this gives if the grant in use is not in a chunk.
  /// Objects in chunks are small. What is left of a span there waits for the
  /// next collection.
  WordBlock _chunkSpan(WordBlock entry) {
    final chunk = f.block(1), old = f.block();
    entry.fork(
      entry.read(heap, heapMode),
      chunk.edge([entry.read(heap, _spans)]),
      old.edge(),
    );
    final span = chunk.parameters.single, some = f.block(), fits = f.block();
    final none = f.block();
    none.end = Return(none.number(0));
    chunk.branch(span, some, none);
    final following = some.read(span, 0), stop = some.read(span, 8);
    final first = some.sum(span, n);
    some.fork(some.less(stop, first), chunk.edge([following]), fits.edge());
    fits.write(heap, _spans, following);
    fits.renew(
      heap,
      span,
      stop,
      cursor: first,
      rest: (fits.read(heap, _cursor), fits.read(heap, _limit)),
    );
    if (stressesCollector) {
      final little = fits.offset(first, _stressSlack);
      fits.write(heap, _limit, fits.smaller(stop, little));
    }
    fits.end = Return(span);
    return old;
  }

  void _narrow(WordBlock narrow, WordBlock wide) {
    final find = f.block(), skip = f.block(), tight = f.block();
    final fits = f.block(), other = f.block(), over = f.block();
    final at = narrow.parameters.single;
    narrow.branch(narrow.less(at, tail), find, over);
    over.write(heap, _scan, tail);
    over.jump(wide);
    final (read, p, q) = _nextRun(find, at, over.edge());
    final size = read.distance(p, q);
    read.branch(
      read.below(read.distance(n, size), read.distance(n, read.number(_wide))),
      fits,
      other,
    );
    // Smaller objects can still use what is too short for this one, which any
    // wide span has room for.
    other.branch(other.less(size, n), tight, skip);
    skip.jump(narrow, [q]);
    tight.write(heap, _scan, p);
    tight.branch(tight.read(heap, _top), wide, skip);
    fits.write(heap, _scan, q);
    fits.jump(grant, [p, q, fits.sum(p, n), p]);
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
    final lines = b.offset(start, space.workStart - 8);
    // The last mark can lie within a word.
    final length = b.offset(b.distance(start, tail), 64 * _granule - 1);
    final stop = b.minus(lines, b.scaled(b.shiftedRight(length, 9), 8));
    final index = b.shiftedRight(b.distance(start, at), 3);
    // Room for eight granules begins where one, two and four shifts together
    // leave a mark of it. The object can do with fewer.
    final beyond = b.offset(
      b.shiftedRight(b.smaller(n, b.number(shortestSpan)), 3),
      -2,
    );
    final second = b.smaller(beyond, b.number(2));
    final third = b.minus(beyond, second);
    b.jump(word, [
      b.minusProduct(lines, b.shiftedRight(index, 6), b.number(8)),
      b.add(ShiftRightByI64(b.number(-1), index, signed: false)),
    ]);

    final [ptr, mask] = word.parameters;
    word.fork(word.less(stop, ptr), read.edge(), none);
    final marks = read.read(ptr, 0), all = read.number(-1);
    final room = read.room(marks, read.read(ptr, -8), [
      read.number(1),
      second,
      third,
    ]);
    final starts = read.both(room, mask);
    read.branch(starts, hit, next);
    next.jump(word, [next.offset(ptr, -8), all]);
    final inside = hit.offset(marks, -_wideMark);
    hit.branch(hit.below(inside, hit.number(_wideMark ~/ 2)), wide, free);
    wide.jump(word, [wide.minusProduct(ptr, inside, wide.number(8)), all]);

    final first = free.add(CountZerosI64(starts));
    final p = free.granule(start, lines, ptr, first);
    final rest = free.shiftedLeft(marks, first);
    final last = free.sum(first, free.add(CountZerosI64(rest)));
    free.fork(free.less(p, tail), begin.edge(), none);
    begin.fork(
      rest,
      done.edge([begin.granule(start, lines, ptr, last)]),
      more.edge([begin.offset(ptr, -8)]),
    );
    final to = more.parameters.single;
    more.fork(more.less(stop, to), later.edge(), done.edge([tail]));
    final occupied = later.read(to, 0);
    later.fork(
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
    final end = entry.read(heap, _end);
    // What may still be used before the next collection.
    final left = entry.unspent(heap, start, end, cursor, limit);
    entry.branch(entry.less(entry.number(0), left), wide, miss);
    final index = wide.offset(start, space.objects);
    _takeSpan(f, space, wide, heap, index, n, miss.edge(), found);

    // Once no narrow span is left, small objects may break up a wide one. The
    // rest of it goes back otherwise, unless it is narrow. Then the larger of
    // it and what is left of the grant serves the next small objects.
    final [lo, hi] = found.parameters;
    final after = found.sum(lo, n), wideSize = found.number(_wide);
    final rest = found.distance(after, hi);
    final more = found.less(found.distance(cursor, limit), rest);
    final over = found.less(
      found.number(-1),
      found.distance(tail, found.read(heap, _scan)),
    );
    final small = found.choose(found.less(n, wideSize), over, found.number(0));
    final isNarrow = found.less(rest, wideSize);
    found.branch(found.choose(isNarrow, more, small), replace, keep);
    keep.charge(heap, lo, after);
    keep.call(_keepSpan, [after, hi]);
    keep.end = Return(lo);
    final most = replace.larger(n, replace.both(left, replace.number(-8)));
    final cut = replace.smaller(hi, replace.sum(lo, most));
    replace.call(_keepSpan, [cut, hi]);
    replace.jump(grant, [lo, cut, after, lo]);

    // Growth extends the grant, so that has to end where the arena does.
    miss.branch(miss.equal(limit, end), none, leave);
    leave.call(_keepSpan, [cursor, limit]);
    leave.jump(grant, [end, end, end, leave.number(0)]);
    none.end = Return(none.number(0));
  }
}

/// Resume after the previous grant. Both bounds are word aligned.
LirFunction _hole(HeapSpace space) {
  final f = WordBuilder(_nextHole);
  final entry = f.block(1);
  final heap = entry.data(heapState);
  final start = entry.read(heap, _start);
  final end = entry.read(heap, _end);
  final at = entry.parameters.single;
  final (b, cursor, limit) = _emptyRun(f, space, entry, start, end, at);
  b.grant(heap, cursor);
  b.write(heap, _limit, limit);
  b.end = Return(cursor);
  return f.finish();
}

(WordBlock, ValueId, ValueId) _emptyRun(
  WordBuilder f,
  HeapSpace space,
  WordBlock entry,
  ValueId start,
  ValueId end,
  ValueId at,
) {
  final lines = entry.offset(start, space.workStart - 8);
  final stop = entry.minus(
    lines,
    entry.divided(entry.distance(start, end), entry.number(8 * _granule)),
  );
  final i = entry.divided(entry.distance(start, at), entry.number(_granule));
  final keep = entry.load(stop, .byte, 7);
  // Two free words followed by a busy one end both scans, even at capacity.
  entry.store(stop, entry.number(63), .byte, 7);
  final index = entry.scaled(entry.divided(i, entry.number(64)), 8);
  final base = entry.minus(lines, index);
  final offset = entry.minusProduct(i, index, entry.number(8));
  final scan = f.block(2), next = f.block(), test = f.block();
  final wide = f.block(), free = f.block();
  entry.jump(scan, [base, offset]);
  final ptr = scan.parameters.first;
  final word = scan.read(ptr, 0);
  // A start needs two clear bits. The last bit can continue into
  // the next bitmap word, which the end scan checks.
  final following = scan.shiftedLeft(word, scan.number(1));
  final busy = scan.either(word, following);
  final starts = scan.turned(busy);
  final bits = scan.shiftedLeft(starts, scan.parameters.last);
  scan.branch(bits, test, next);
  final inside = test.offset(word, -_wideMark);
  test.branch(test.below(inside, test.number(_wideMark ~/ 2)), wide, free);
  wide.jump(scan, [
    wide.minusProduct(ptr, inside, wide.number(8)),
    wide.number(0),
  ]);
  next.jump(scan, [next.offset(ptr, -8), next.number(0)]);
  final count = free.add(CountZerosI64(bits));
  final bit = free.sum(scan.parameters.last, count);
  final first = free.advance(bit, free.distance(ptr, lines), 8);
  // The first free bit belongs to this word. Only an empty suffix
  // needs a later word to find the end of the run.
  final rest = free.shiftedLeft(word, bit);
  final more = f.block(1);
  final b = f.block(2);
  free.fork(rest, b.edge([first, rest]), more.edge([ptr]));
  final p = more.offset(more.parameters.single, -8);
  final occupied = more.read(p, 0);
  final span = more.distance(p, lines);
  more.fork(occupied, b.edge([more.scaled(span, 8), occupied]), more.edge([p]));
  final endCount = b.add(CountZerosI64(b.parameters.last));
  final last = b.sum(b.parameters.first, endCount);
  b.store(stop, keep, .byte, 7);
  final cursor = b.advance(start, first, _granule);
  final to = b.advance(start, last, _granule);
  return (b, cursor, b.smaller(end, to));
}
