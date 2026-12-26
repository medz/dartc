part of '../dartc_runtime.dart';

/// How large the chunks are together, and whether it is better to have none.
(ValueId, ValueId) _chunkBytes(WordBlock b, ValueId heap) {
  final budget = b.read(heap, _budget), again = b.read(heap, _reread);
  final near = b.smaller(
    b.shiftedRight(budget, 1),
    b.number(_nearNooks * _nook),
  );
  final far = b.larger(near, b.scaled(again, 4));
  final most = b.smaller(budget, b.number(_mostNooks * _nook));
  final all = b.add(AndI64(b.smaller(far, most), b.number(-_nook)));
  return (all, b.vain(again, all));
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
LirFunction _armNooks() {
  final f = WordBuilder(_arm), b = f.block();
  final begin = f.block(), leave = f.block();
  leave.end = Return(leave.number(0));
  final heap = b.add(DataAddress(heapState));
  final start = b.read(heap, _start);
  // No chunk lies in the upper half of the reservation.
  final late = b.shiftedRight(b.distance(start, b.read(heap, _end)), 32);
  final (wanted, vain) = _chunkBytes(b, heap);
  final never = b.add(OrI64(b.read(heap, _still), late));
  final rests = b.add(OrI64(b.read(heap, _rests), vain));
  b.end = Branch(b.add(OrI64(never, rests)), leave.edge(), begin.edge());

  final find = f.block(3), none = f.block(), last = f.block();
  final grow = f.block(), fewer = f.block(), rest = f.block();
  final got = f.block(2), fill = f.block(2), next = f.block();
  final done = f.block(1);
  begin.end = Jump(find.edge([wanted, wanted, begin.number(0)]));
  final [left, size, count] = find.parameters;
  final room = find.call(_reuse, [find.offset(size, _nook)]);
  find.end = Branch(room, got.edge([room, size]), none.edge());
  final half = none.add(
    AndI64(none.shiftedRight(size, 1), none.number(-_nook)),
  );
  none.end = Branch(half, find.edge([left, half, count]), last.edge());
  // The chunks may come on top of what the program may use. Beyond that the
  // arena grows for them only by a small part of it, all in all.
  final usable = last.sum(last.read(heap, _old), last.read(heap, _budget));
  final arena = last.distance(start, last.read(heap, _end));
  final near = last.sum(usable, last.shiftedRight(usable, _narrow));
  final apart = last.less(last.sum(near, last.distance(left, wanted)), arena);
  final before = last.read(heap, _grown), grown = last.sum(before, left);
  final much = last.less(arena, last.scaled(grown, _leastShare));
  last.end = Branch(last.add(AndI64(apart, much)), fewer.edge(), grow.edge());
  // This cannot collect, as nothing counts as spent.
  grow.write(heap, _grown, grow.add(SelectI64(apart, grown, before)));
  grow.write(heap, _spent, grow.number(-_inChunks));
  final more = grow.add(
    CallDirect(allocateObject, [grow.number(0), grow.offset(left, _nook)]),
  );
  grow.end = Jump(got.edge([more, left]));
  fewer.end = Branch(
    fewer.less(wanted, fewer.scaled(left, 2)),
    rest.edge(),
    done.edge([count]),
  );
  rest.spendGrant(heap);
  _leaveNooks(f, rest, heap, count, leave.edge());

  final [at, bytes] = got.parameters;
  final (from, to) = _alignedPart(got, start, at, bytes);
  got.end = Jump(fill.edge([from, count]));
  final [nook, i] = fill.parameters;
  fill.write(fill.advance(heap, i, 8), _nookList, nook);
  final after = fill.offset(nook, _nook), number = fill.offset(i, 1);
  fill.end = Branch(
    fill.less(after, to),
    fill.edge([after, number]),
    next.edge(),
  );
  final missing = next.distance(bytes, left);
  next.end = Branch(
    missing,
    find.edge([missing, next.smaller(size, missing), number]),
    done.edge([number]),
  );
  _enterNooks(done, heap, done.parameters.single);
  done.end = Jump(leave.edge());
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
  final from = b.sum(start, b.add(AndI64(above, b.number(-_nook))));
  final to = b.sum(from, bytes);
  b.call(_keepSpan, [at, from]);
  b.call(_keepSpan, [to, b.offset(b.sum(at, bytes), _nook)]);
  return (from, to);
}

/// Lets new objects go into the first [count] chunks.
void _enterNooks(WordBlock done, ValueId heap, ValueId count) {
  // What moves goes only into wide spans and gaps. Marks come and go meanwhile.
  done.call(_keepGaps, []);
  done.write(heap, _scan, done.number(-1 >>> 1));
  done.write(heap, _chunks, count);
  done.write(heap, _armedChunks, count);
  done.spendGrant(heap);
  done.write(heap, _added, done.number(-1 >>> 1));
  done.call(_exchange, [done.number(0)]);
  done.call(_keepNooks, [done.number(1)]);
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
  b.end = Jump(each.edge([b.number(0), b.number(0), b.number(0)]));
  final [i, from, to] = each.parameters;
  each.end = Branch(each.less(i, count), read.edge(), done.edge());
  final nook = read.read(read.advance(heap, i, 8), _nookList);
  final after = read.offset(nook, _nook), number = read.offset(i, 1);
  read.end = Branch(
    read.distance(to, nook),
    apart.edge(),
    each.edge([number, from, after]),
  );
  apart.call(_keepSpan, [from, to]);
  apart.end = Jump(each.edge([number, nook, after]));
  done.call(_keepSpan, [from, to]);
  done.end = Jump(next);
}
