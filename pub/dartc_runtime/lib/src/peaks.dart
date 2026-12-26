part of '../dartc_runtime.dart';

extension on WordBlock {
  /// Where the chunk of pages that has [address] begins.
  ValueId start(ValueId address) => add(AndI64(address, number(-_chunk)));

  /// Where the largest arena so far ended.
  ValueId former(ValueId heap) => sum(read(heap, _start), read(heap, _largest));

  /// What may still be used before the next collection, if the grant from
  /// [cursor] to [limit] is given back.
  ValueId unspent(
    ValueId heap,
    ValueId start,
    ValueId end,
    ValueId cursor,
    ValueId limit,
  ) {
    final kept = sum(read(heap, _old), read(heap, _idle));
    final gone = sum(kept, read(heap, _spent));
    final grant = distance(cursor, limit);
    return sum(distance(gone, distance(start, end)), grant);
  }
}

extension on _Settling {
  /// How large the arena is from now on, and one if the program no longer uses
  /// as much of it, so that the rest can go back to the system.
  ///
  /// A former peak is given up once the program went without it for as long as
  /// it had run before, or while it was granted that peak many times. So even one
  /// that always returns to its peak pays little for new pages. One that still
  /// needs a good part of the peak waits several times as long: with less room
  /// it would trace what lives more often, and it gets back less.
  (WordBlock, ValueId, ValueId) _share(
    WordBlock b,
    ValueId wanted,
    ValueId current,
    ValueId youngOnly,
  ) {
    final needs = f.block(2), full = f.block(), calm = f.block();
    final settled = f.block(), fewer = f.block(), stay = f.block();
    final next = f.block(2);
    final used = b.distance(b.read(heap, _idle), current);
    final granted = b.sum(b.read(heap, _granted), b.read(heap, _spent));
    b.write(heap, _granted, granted);
    final largest = b.larger(b.read(heap, _largest), current);
    b.write(heap, _largest, largest);
    final twice = b.scaled(wanted, 2);
    final more = b.add(
      SelectI64(
        b.less(used, wanted),
        b.larger(wanted, b.smaller(largest, twice)),
        used,
      ),
    );
    b.end = Branch(
      b.less(used, twice),
      needs.edge([more, b.number(0)]),
      full.edge(),
    );
    stay.end = Jump(next.edge([used, stay.number(0)]));
    full.end = Branch(youngOnly, stay.edge(), calm.edge());
    final last = calm.read(heap, _needed);
    final least = calm.smaller(last, calm.scaled(largest, 16));
    final need = calm.add(UnsignedDivideI64(calm.scaled(twice, 16), used));
    final patience = calm.add(MulI64(least, calm.offset(need, 1)));
    calm.end = Branch(
      calm.less(calm.distance(last, granted), patience),
      stay.edge(),
      settled.edge(),
    );
    // To read the marks takes the longer the larger the arena is.
    final few = settled.larger(
      twice,
      settled.start(settled.shiftedRight(current, 3)),
    );
    settled.end = Branch(
      settled.less(used, settled.scaled(few, 2)),
      stay.edge(),
      fewer.edge(),
    );
    // The peak may have left many remembered objects on the work stack. It is
    // empty now, and had room for a word for the smallest object.
    _discard(fewer, pages, bottom, fewer.shiftedRight(current, 1));
    fewer.end = Jump(needs.edge([few, fewer.number(1)]));
    needs.write(heap, _needed, granted);
    needs.end = Jump(next.edge(needs.parameters));
    final [share, given] = next.parameters;
    final bytes = next.larger(current, share);
    next.write(heap, _idle, next.distance(share, bytes));
    return (next, bytes, given);
  }
}

/// Goes to [next] after the whole chunks between [p] and [q], two ends of a
/// span, went back to the system if [gives] says so.
void _giveSpan(
  WordBuilder f,
  WordBlock b,
  PageServices pages,
  ValueId gives,
  ValueId p,
  ValueId q,
  Edge next,
) {
  final give = f.block();
  // The links of the index are at the start of a span. A chunk is a multiple of
  // the pages of every system.
  final from = b.start(b.offset(p, _chunk + 23));
  final bytes = b.distance(from, b.start(q));
  final some = b.less(b.number(0), bytes);
  b.end = Branch(b.add(SelectI64(some, gives, b.number(0))), give.edge(), next);
  _discard(give, pages, from, bytes);
  give.end = Jump(next);
}

/// Indexes the wide spans after a collection. What follows the last mark
/// becomes the grant, however little it is, where growth can extend it in
/// place. No other span reaches into it.
LirFunction _gather(PageServices pages, {required bool moves}) {
  final f = WordBuilder(_gatherSpans), b = f.block(1), done = f.block(1);
  final gives = b.parameters.single, tail = done.parameters.single;
  final heap = b.add(DataAddress(heapState));
  final start = b.read(heap, _start), end = b.read(heap, _end);
  if (moves) {
    b.end = Jump(
      done.edge([
        b.call(_walkSpans, [start, end, gives]),
      ]),
    );
  } else {
    _walkFree(f, b, pages, start: start, end: end, gives: gives, done: done);
  }
  done.write(heap, moves ? _lastMark : _tail, tail);
  _endSooner(f, done, pages, heap, start, end, tail);
  return f.finish();
}

/// Makes what follows [tail] the grant and returns. The arena ends sooner if
/// there is nothing where the program does without.
void _endSooner(
  WordBuilder f,
  WordBlock b,
  PageServices pages,
  ValueId heap,
  ValueId start,
  ValueId end,
  ValueId tail,
) {
  final ended = f.block(), shorter = f.block();
  final size = b.distance(start, end), idle = b.read(heap, _idle);
  final used = b.larger(
    b.chunks(b.distance(start, tail)),
    b.distance(idle, size),
  );
  final least = b.sum(start, used);
  b.renew(heap, tail, least);
  final less = b.distance(used, size);
  b.end = Branch(less, shorter.edge(), ended.edge());
  shorter.write(heap, _idle, shorter.distance(less, idle));
  shorter.write(heap, _end, least);
  _discard(shorter, pages, least, less);
  shorter.end = Jump(ended.edge());
  ended.end = Return(ended.number(0));
}

/// Gives the memory of whole pages back. What they hold after that can be zeros
/// or not.
void _discard(WordBlock b, PageServices pages, ValueId from, ValueId bytes) {
  if (pages.discard case final discard?) {
    b.call(discard, [from, bytes, b.number(4)]); // MADV_DONTNEED
  } else {
    _mapPages(b, pages, bytes, at: from);
  }
}
