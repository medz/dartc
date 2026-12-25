part of '../dartc_runtime.dart';

extension on WordBlock {
  /// Where the chunk of pages that has [address] begins.
  ValueId start(ValueId address) => add(AndI64(address, number(-_chunk)));

  ValueId state(ValueId heap, int slot) => add(LoadWord(heap, .word, slot));

  /// Where the largest arena so far ended.
  ValueId former(ValueId heap) =>
      add(AddI64(state(heap, _start), state(heap, _largest)));

  /// What may still be used before the next collection, if the grant from
  /// [cursor] to [limit] is given back.
  ValueId unspent(
    ValueId heap,
    ValueId start,
    ValueId end,
    ValueId cursor,
    ValueId limit,
  ) {
    final kept = add(AddI64(state(heap, _old), state(heap, _idle)));
    final gone = add(AddI64(kept, state(heap, _spent)));
    final grant = distance(cursor, limit);
    return add(AddI64(distance(gone, distance(start, end)), grant));
  }
}

extension on _Collector {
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
    final used = b.distance(b.state(heap, _idle), current);
    final granted = b.add(
      AddI64(b.state(heap, _granted), b.state(heap, _spent)),
    );
    b.add(StoreWord(heap, granted, .word, _granted));
    final largest = b.larger(b.state(heap, _largest), current);
    b.add(StoreWord(heap, largest, .word, _largest));
    final twice = b.scaled(wanted, 2);
    final more = b.add(
      SelectI64(
        b.add(SignedLessI64(used, wanted)),
        b.larger(wanted, b.smaller(largest, twice)),
        used,
      ),
    );
    b.end = Branch(
      b.add(SignedLessI64(used, twice)),
      needs.edge([more, b.number(0)]),
      full.edge(),
    );
    stay.end = Jump(next.edge([used, stay.number(0)]));
    full.end = Branch(youngOnly, stay.edge(), calm.edge());
    final last = calm.state(heap, _needed);
    final least = calm.smaller(last, calm.scaled(largest, 16));
    final need = calm.add(UnsignedDivideI64(calm.scaled(twice, 16), used));
    final patience = calm.add(MulI64(least, calm.offset(need, 1)));
    calm.end = Branch(
      calm.add(SignedLessI64(calm.distance(last, granted), patience)),
      stay.edge(),
      settled.edge(),
    );
    // To read the marks takes the longer the larger the arena is.
    final few = settled.larger(
      twice,
      settled.start(settled.shiftedRight(current, 3)),
    );
    settled.end = Branch(
      settled.add(SignedLessI64(used, settled.scaled(few, 2))),
      stay.edge(),
      fewer.edge(),
    );
    // The peak may have left many remembered objects on the work stack. It is
    // empty now, and had room for a word for the smallest object.
    _discard(fewer, pages, bottom, fewer.shiftedRight(current, 1));
    fewer.end = Jump(needs.edge([few, fewer.number(1)]));
    needs.add(StoreWord(heap, granted, .word, _needed));
    needs.end = Jump(next.edge(needs.parameters));
    final [share, given] = next.parameters;
    final bytes = next.larger(current, share);
    next.add(StoreWord(heap, next.distance(share, bytes), .word, _idle));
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
  final some = b.add(SignedLessI64(b.number(0), bytes));
  b.end = Branch(b.add(SelectI64(some, gives, b.number(0))), give.edge(), next);
  _discard(give, pages, from, bytes);
  give.end = Jump(next);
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
  final size = b.distance(start, end), idle = b.state(heap, _idle);
  final used = b.larger(
    b.chunks(b.distance(start, tail)),
    b.distance(idle, size),
  );
  final least = b.add(AddI64(start, used));
  b.renew(heap, tail, least);
  b.add(StoreWord(heap, tail, .word, _tail));
  final less = b.distance(used, size);
  b.end = Branch(less, shorter.edge(), ended.edge());
  shorter.add(StoreWord(heap, shorter.distance(less, idle), .word, _idle));
  shorter.add(StoreWord(heap, least, .word, _end));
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
