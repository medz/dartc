part of '../dartc_runtime.dart';

/// How large the chunks are together if new objects may take [budget] in them,
/// and whether it is better to have none.
(ValueId, ValueId) _chunkBytes(WordBlock b, ValueId heap, ValueId budget) {
  if (stressesCollector) {
    final count = min(_stressChunks, _mostNooks);
    return (b.number(count * _nook), b.number(0));
  }
  final again = b.read(heap, _reread);
  final near = b.smaller(
    b.shiftedRight(budget, 1),
    b.number(_nearNooks * _nook),
  );
  final far = b.larger(near, b.scaled(again, 4));
  final most = b.smaller(budget, b.number(_mostNooks * _nook));
  final all = b.both(b.smaller(far, most), b.number(-_nook));
  return (all, b.vain(again, all));
}

/// How much new objects may take in chunks. The pages that the program had
/// before in the arena cost nothing more, so they may use those too. A part is
/// for what lies too far apart, or the arena would grow for the chunks each
/// time. A small arena cannot spare much. What is too large for a chunk gets no
/// more than the budget, as it often finds no span and takes new pages.
ValueId _chunkBudget(WordBlock b, ValueId heap) {
  final bytes = b.distance(b.read(heap, _start), b.read(heap, _end));
  final used = b.distance(b.read(heap, _idle), bytes);
  final part = b.shiftedRight(used, 3);
  final small = b.less(used, b.number(_nearNooks * _nook));
  final apart = b.choose(small, part, b.scaled(part, 2));
  final paid = b.distance(b.sum(b.read(heap, _old), apart), used);
  return b.larger(b.read(heap, _budget), paid);
}

/// The arena may grow by one part of so many for chunks that would find a place
/// if what lives did not lie so far apart.
const _leastShare = 8;

/// By how many bits to shift what the program may use for what it cannot reach
/// at the narrow ends of spans.
const _narrow = 4;

/// Takes chunks out of the free spans that were just gathered. New objects go
/// there from now on. The arena grows for those that find none, but not where
/// objects just lie too far apart in it: then there are fewer chunks, or none if
/// most of them find no span.
LirFunction _armNooks(HeapSpace space) {
  final f = WordBuilder(_arm), b = f.block();
  final begin = f.block(), leave = f.block();
  leave.end = Return(leave.number(0));
  final heap = b.data(heapState);
  final start = b.read(heap, _start);
  // No chunk lies in the upper half of the reservation.
  final all = b.distance(start, b.read(heap, _end));
  final late = b.shiftedRight(all, space.bits - 1);
  final budget = _chunkBudget(b, heap);
  final (wanted, vain) = _chunkBytes(b, heap, budget);
  final never = b.either(b.read(heap, _still), late);
  final rests = b.either(b.read(heap, _rests), vain);
  b.branch(b.either(never, rests), leave, begin);

  final find = f.block(3), none = f.block(), last = f.block();
  final grow = f.block(), fewer = f.block(), rest = f.block();
  final got = f.block(2), fill = f.block(2), next = f.block();
  final done = f.block(1);
  begin.jump(find, [wanted, wanted, begin.number(0)]);
  final [left, size, count] = find.parameters;
  final room = find.call(_reuse, [find.offset(size, _nook)]);
  find.fork(room, got.edge([room, size]), none.edge());
  final half = none.both(none.shiftedRight(size, 1), none.number(-_nook));
  none.fork(half, find.edge([left, half, count]), last.edge());
  // The chunks may come on top of what the program may use. Beyond that the
  // arena grows for them only by a small part of it, all in all.
  final usable = last.sum(last.read(heap, _old), budget);
  final arena = last.distance(start, last.read(heap, _end));
  final near = last.sum(usable, last.shiftedRight(usable, _narrow));
  final apart = last.less(last.sum(near, last.distance(left, wanted)), arena);
  final before = last.read(heap, _grown), grown = last.sum(before, left);
  final much = last.less(arena, last.scaled(grown, _leastShare));
  last.branch(
    stressesCollector ? last.number(0) : last.both(apart, much),
    fewer,
    grow,
  );
  // This cannot collect, as nothing counts as spent.
  grow.write(heap, _grown, grow.choose(apart, grown, before));
  grow.write(heap, heapSpent, grow.number(-inChunks));
  final more = grow.call(allocateObject, [
    grow.offset(left, _nook),
    grow.number(0),
  ]);
  grow.jump(got, [more, left]);
  fewer.fork(
    fewer.less(wanted, fewer.scaled(left, 2)),
    rest.edge(),
    done.edge([count]),
  );
  rest.spendGrant(heap);
  _leaveNooks(f, rest, heap, count, leave.edge());

  final [at, bytes] = got.parameters;
  final (from, to) = _alignedPart(got, start, at, bytes);
  got.jump(fill, [from, count]);
  final [nook, i] = fill.parameters;
  fill.write(fill.advance(heap, i, 8), heapNooks, nook);
  final after = fill.offset(nook, _nook), number = fill.offset(i, 1);
  fill.fork(fill.less(after, to), fill.edge([after, number]), next.edge());
  final missing = next.distance(bytes, left);
  next.fork(
    missing,
    find.edge([missing, next.smaller(size, missing), number]),
    done.edge([number]),
  );
  _enterNooks(done, heap, done.parameters.single);
  done.jump(leave);
  return f.finish();
}

/// The ends of [bytes] for chunks in the span at [at], which has room for one
/// more. The index gets the rest of it.
(ValueId, ValueId) _alignedPart(
  WordBlock b,
  ValueId start,
  ValueId at,
  ValueId bytes,
) {
  final above = b.offset(b.distance(start, at), _nook - 1);
  final from = b.sum(start, b.both(above, b.number(-_nook)));
  final to = b.sum(from, bytes);
  b.call(_keepSpan, [at, from]);
  b.call(_keepSpan, [to, b.offset(b.sum(at, bytes), _nook)]);
  return (from, to);
}

/// Lets new objects go into the first [count] chunks.
void _enterNooks(WordBlock done, ValueId heap, ValueId count) {
  // What moves goes only into wide spans and gaps. Marks come and go meanwhile.
  done.call(keepGaps, []);
  done.write(heap, _scan, done.number(-1 >>> 1));
  done.write(heap, heapChunks, count);
  done.write(heap, _armedChunks, count);
  done.spendGrant(heap);
  done.write(heap, _added, done.number(-1 >>> 1));
  done.call(exchangeGrants, [done.number(0)]);
  done.call(keepNooks, [done.number(1)]);
}

/// Puts the first [count] chunks back into the index, those that follow each
/// other as one span, and goes to [next].
void _leaveNooks(
  WordBuilder f,
  WordBlock b,
  ValueId heap,
  ValueId count,
  Edge next,
) {
  final each = f.block(3), read = f.block(), apart = f.block();
  final done = f.block();
  b.jump(each, [b.number(0), b.number(0), b.number(0)]);
  final [i, from, to] = each.parameters;
  each.branch(each.less(i, count), read, done);
  final nook = read.read(read.advance(heap, i, 8), heapNooks);
  final after = read.offset(nook, _nook), number = read.offset(i, 1);
  read.fork(
    read.distance(to, nook),
    apart.edge(),
    each.edge([number, from, after]),
  );
  apart.call(_keepSpan, [from, to]);
  apart.jump(each, [number, nook, after]);
  done.call(_keepSpan, [from, to]);
  done.end = Jump(next);
}
