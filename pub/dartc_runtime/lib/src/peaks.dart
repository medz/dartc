part of '../dartc_runtime.dart';

extension on WordBlock {
  /// Where the chunk of pages that has [address] begins.
  ValueId start(ValueId address) => add(AndI64(address, number(-_chunk)));

  /// Where the largest arena so far ended.
  ValueId former(ValueId heap) => sum(read(heap, _start), read(heap, _largest));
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
  ///
  /// A frugal program, which has said that a peak is over, gives that up at once,
  /// and its arena never again gets far ahead of what it needs.
  (WordBlock, ValueId, ValueId) _share(
    WordBlock b,
    ValueId wanted,
    ValueId current,
    ValueId youngOnly,
  ) {
    final needs = f.block(2), full = f.block(), calm = f.block();
    final settled = f.block(), fewer = f.block(), stay = f.block();
    final next = f.block(2);
    final used = b.distance(b.read(heap, heapIdle), current);
    final granted = b.grantedSoFar(heap);
    b.write(heap, _granted, granted);
    final largest = b.larger(b.read(heap, _largest), current);
    b.write(heap, _largest, largest);
    final frugal = features.entries.contains(accountExternal)
        ? b.less(b.read(heap, _needed), b.number(0))
        : null;
    final twice = b.scaled(wanted, 2);
    final enough = frugal == null
        ? twice
        : b.choose(
            frugal,
            b.sum(wanted, b.start(b.shiftedRight(wanted, 2))),
            twice,
          );
    final more = b.choose(
      b.less(used, wanted),
      b.larger(wanted, b.smaller(largest, enough)),
      used,
    );
    b.fork(b.less(used, enough), needs.edge([more, b.number(0)]), full.edge());
    stay.jump(next, [used, stay.number(0)]);
    full.branch(youngOnly, stay, calm);
    final last = calm.read(heap, _needed);
    final least = calm.smaller(last, calm.scaled(largest, 16));
    final need = calm.divided(calm.scaled(enough, 16), used);
    final patience = calm.times(least, calm.offset(need, 1));
    calm.branch(
      calm.less(calm.distance(last, granted), patience),
      stay,
      settled,
    );
    // To read the marks takes the longer the larger the arena is.
    final few = settled.larger(
      enough,
      settled.start(settled.shiftedRight(current, 3)),
    );
    var worth = settled.scaled(few, 2);
    if (frugal != null) worth = settled.choose(frugal, few, worth);
    settled.branch(settled.less(used, worth), stay, fewer);
    // The peak may have left many remembered objects on the work stack. It is
    // empty now, and had room for a word for the smallest object.
    final places = fewer.shiftedRight(current, 1);
    if (features.plan.commitsOnUse) {
      fewer.call(retirePages, [bottom, places]);
    } else {
      _discard(fewer, pages, bottom, places);
    }
    fewer.jump(needs, [few, fewer.number(1)]);
    final since = frugal == null
        ? granted
        : needs.choose(frugal, needs.number(-1), granted);
    needs.write(heap, _needed, since);
    needs.jump(next, needs.parameters);
    final [share, given] = next.parameters;
    final bytes = next.larger(current, share);
    next.write(heap, heapIdle, next.distance(share, bytes));
    return (next, bytes, given);
  }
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
