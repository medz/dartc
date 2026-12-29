part of '../dartc_runtime.dart';

/// Ends a collection, after which nothing waits for a visit. The parameters are
/// the bytes that had marks before, whether the collection was a young one, and
/// whether the chunks were full. Gives two if another collection has to follow
/// at once, and otherwise what [_collectGarbage] does.
const _settleHeap = Declaration(library: 'dartc:runtime', name: 'settle');

/// Where the pages of the arena become large.
const _largeArena = 1 << 24, _smallPage = 4096;

/// What follows once all that is live has its marks: how much the program may
/// use until the next collection, and where it finds that.
abstract base class _Settling(
  final PageServices pages,
  super.features,
  super.id,
) extends _Tracer {
  late final ValueId end;

  /// Whether the chunks were full.
  late final ValueId full;

  /// Begins another collection.
  late final WordBlock again;

  bool get everyAllocation => features.plan.everyAllocation;

  /// If the program only used up its chunks, it goes on in those that are empty
  /// again, and this returns at once. Otherwise it starts anew without any. The
  /// block that this gives follows a collection that began so.
  WordBlock _finishMoving(WordBlock drained) {
    final moved = f.block(), quick = f.block(), slow = f.block();
    final rest = f.block();
    final chunks = drained.read(heap, _chunks);
    drained.branch(chunks, moved, rest);
    // Where the arena grew for them, objects from the chunks lie now.
    moved.write(heap, _added, moved.number(-1 >>> 1));
    final read = moved.read(heap, _scanned);
    moved.write(heap, _reread, read);
    final zero = moved.number(0);
    final spent = moved.offset(moved.read(heap, _spent), _inChunks);
    moved.write(heap, _spent, spent);
    moved.write(heap, _fixed, moved.distance(chunks, moved.read(heap, _fixed)));
    // What was made elsewhere may have died too, so look for it rather than let
    // the arena grow by more than a budget.
    final room = moved.either(
      moved.read(heap, _top),
      moved.less(spent, moved.read(heap, _budget)),
    );
    final threshold = moved.read(heap, _threshold);
    final due = moved.less(_live(moved), moved.choose(room, threshold, zero));
    if (stressesCollector) {
      final tally = moved.sum(spent, moved.read(heap, _granted));
      final often = moved.choose(
        moved.seldom(tally, _stressFull),
        zero,
        moved.less(_live(moved), threshold),
      );
      final again = moved.choose(full, often, zero);
      final now = f.block();
      moved.branch(again, quick, now);
      now.write(heap, _threshold, zero);
      now.jump(slow);
    } else {
      // Where it read too much again, other chunks or none are better.
      final enough = moved.choose(
        moved.vain(read, moved.scaled(chunks, _nook)),
        zero,
        due,
      );
      final again = moved.choose(full, enough, zero);
      moved.branch(again, quick, slow);
    }
    quick.call(_exchange, [quick.number(0)]);
    final kept = quick.call(_keepNooks, [quick.number(_mostPins)]);
    final ready = f.block();
    quick.branch(
      quick.less(quick.read(heap, _armedChunks), quick.scaled(kept, 2)),
      ready,
      slow,
    );
    ready.end = Return(ready.number(1));
    slow.call(_keepNooks, [slow.number(0)]);
    slow.jump(again);
    return rest;
  }

  /// The bytes of the marked objects and of what they hold elsewhere.
  ValueId _live(WordBlock b) {
    final marked = b.read(heap, _old);
    return features.native ? b.sum(marked, b.read(heap, _external)) : marked;
  }

  /// What the program may allocate until the next collection. It pays for
  /// what every collection reads again: the stack, the remembered objects
  /// and the marks among which the allocator looks for space.
  ///
  /// Each byte of room costs memory, and tracing costs time once per room.
  /// The sum is least where the room grows with the root of what is traced.
  /// The numbers and text in an array are not.
  ValueId _allowance(WordBlock b, ValueId marked) {
    final read = b.read(heap, _scanned);
    final marks = b.divided(marked, b.number(_granule));
    final repeated = b.offset(
      b.sum(read, marks),
      stressesCollector ? 3 * _chunk : _minimumWindow,
    );
    final traced = reuse ? b.minus(marked, b.read(heap, _untraced)) : marked;
    final root = b.add(
      F64ToSignedI64(
        .towardZero,
        b.add(SqrtF64(b.add(SignedI64ToF64(traced)))),
      ),
    );
    var room = b.scaled(root, _rootScale);
    if (moves) {
      final long = b.less(b.number(_longRun), b.read(heap, _granted));
      room = b.choose(long, room, b.shiftedRight(room, 1));
    }
    return b.larger(repeated, room);
  }

  void _resize(WordBlock drained, ValueId before, ValueId? youngOnly) {
    final due = f.block();
    var sized = f.block();
    final marked = drained.read(heap, _old);
    final live = features.native
        ? drained.sum(marked, drained.read(heap, _external))
        : marked;
    final budget = _allowance(drained, marked);
    final wanted = drained.chunks(drained.sum(marked, budget), most: _reserve);
    final current = drained.distance(start, end);
    if (youngOnly == null) {
      drained.jump(due);
    } else {
      // Garbage never makes the arena grow. What young collections kept may
      // have died since, so trace all of it before asking for more.
      final kept = f.block(), trace = f.block();
      drained.branch(youngOnly, kept, due);
      final threshold = kept.read(heap, _threshold);
      kept.branch(
        kept.choose(
          kept.less(live, threshold),
          stressesCollector
              ? kept.seldom(
                  kept.sum(kept.read(heap, _granted), kept.read(heap, _spent)),
                  2,
                )
              : kept.number(0),
          kept.less(current, wanted),
        ),
        trace,
        sized,
      );
      trace.write(heap, _threshold, trace.number(0));
      trace.jump(again);
    }
    final room = _spare(due, live, before, marked, budget);
    due.write(heap, _threshold, due.sum(live, room));
    if (moves) _judge(due, before, marked);
    due.jump(sized);

    if (!moves) sized.write(heap, _budget, budget);
    if (features.native) {
      final external = sized.read(heap, _external);
      final more = sized.larger(sized.shiftedRight(external, 1), budget);
      final limit = sized.sum(external, more);
      sized.write(heap, _externalLimit, limit);
    }
    ValueId? given;
    var bytes = sized.larger(current, wanted);
    if (reuse) {
      (sized, bytes, given) = _share(sized, wanted, current, youngOnly!);
    }
    if (moves) _lend(sized, marked, budget, bytes);
    var finish = reuse ? f.block() : sized;
    if (reuse) {
      _clear(
        sized,
        sized.offset(start, _reserve),
        sized.number(_indexBytes),
        finish,
      );
    }
    if (moves) finish = _askForLargePages(finish, bytes);
    final stop = finish.sum(start, bytes);
    if (pages.commit != null) finish.call(_extendHeap, [start, end, stop]);
    finish.write(heap, _end, stop);
    if (reuse) {
      finish.adds(heap, end);
      finish.write(heap, _top, finish.number(0));
      finish.write(heap, _spent, finish.number(0));
      finish.write(heap, _scan, start);
      finish.call(_gatherSpans, [given!]);
      if (moves) finish.call(_arm, []);
    } else {
      final cursor = finish.call(_nextHole, [start]);
      if (everyAllocation) {
        finish.write(heap, _limit, cursor);
      }
    }
    finish.end = Return(youngOnly ?? finish.number(0));
  }

  /// Lets new objects use the pages that the program had before in the arena of
  /// so many [bytes], if those are more than its [budget]. They cost nothing
  /// more. A part is for what lies too far apart, or the arena would grow for the
  /// chunks each time. A small arena cannot spare much.
  void _lend(WordBlock b, ValueId marked, ValueId budget, ValueId bytes) {
    final used = b.distance(b.read(heap, _idle), bytes);
    final part = b.shiftedRight(used, 3);
    final small = b.less(used, b.number(_nearNooks * _nook));
    final apart = b.choose(small, part, b.scaled(part, 2));
    final paid = b.distance(b.sum(marked, apart), used);
    b.write(heap, _budget, b.larger(budget, paid));
  }

  /// Has the system use large pages for an arena of so many [bytes] from now on,
  /// if that is large. What reads all over it then finds the places of its pages
  /// sooner. A small one would only take more memory. So would one that has given
  /// blocks back: the system fills a large page up again if any of it is in use.
  ///
  /// The range starts 4 KB into the arena. A system with larger pages than that
  /// refuses it, and there a large page can have half a gigabyte.
  WordBlock _askForLargePages(WordBlock b, ValueId bytes) {
    final advice = pages.large;
    if (advice == null) return b;
    final ask = f.block()..cold = true, next = f.block();
    b.branch(b.less(b.number(_largeArena), bytes), ask, next);
    ask.call(discardPages, [
      ask.offset(start, _smallPage),
      ask.number(_reserve - _smallPage),
      ask.choose(
        ask.read(heap, _idle),
        ask.number(advice + 1),
        ask.number(advice),
      ),
    ]);
    ask.jump(next);
    return next;
  }

  /// Decides whether new objects go into chunks until the next full collection.
  /// Where most of them live on, but half of what was kept has died since, as in
  /// a cache, a copy of each is in vain, and they are better off in the gaps that
  /// the others leave.
  void _judge(WordBlock b, ValueId before, ValueId marked) {
    final kept = b.distance(b.read(heap, _lived), before);
    final all = b.read(heap, _granted);
    final given = b.distance(b.read(heap, _grantedThen), all);
    // A copy counts as granted too.
    final many = b.less(given, b.advance(kept, kept, 2));
    final died = b.less(kept, b.scaled(b.distance(marked, before), 2));
    b.write(
      heap,
      _rests,
      stressesCollector ? b.seldom(all, 4) : b.both(many, died),
    );
    b.write(
      heap,
      _sparse,
      stressesCollector ? b.seldom(all, 1, by: 0x1e3779b97f4a7c15) : died,
    );
    // What made the chunks a bad bargain may be over, so try them again.
    b.write(heap, _reread, b.shiftedRight(b.read(heap, _reread), 1));
    b.write(heap, _lived, marked);
    b.write(heap, _grantedThen, all);
  }

  /// How much young collections may add before the next full one. Where all
  /// that they kept has died since, half as much as lives is the most to keep
  /// again. Where none has, tracing was in vain. Less than one budget cannot
  /// pay for a trace of its own.
  ValueId _spare(
    WordBlock b,
    ValueId live,
    ValueId before,
    ValueId marked,
    ValueId budget,
  ) {
    final died = b.minus(before, marked);
    final most = b.smaller(live, b.minus(live, died));
    return b.larger(b.larger(b.shiftedRight(live, 1), most), budget);
  }

  /// Zeroes [bytes] from [from] on, ending [at], then goes to [next].
  void _clear(WordBlock at, ValueId from, ValueId bytes, WordBlock next) {
    if (reuse) {
      at.call(Declaration(library: 'libc', name: 'memset'), [
        from,
        at.number(0),
        bytes,
      ]);
      at.jump(next);
      return;
    }
    final to = at.sum(from, bytes);
    // The region consists of a positive whole number of words.
    final word = f.block(1);
    at.jump(word, [from]);
    final address = word.parameters.single;
    word.write(address, 0, word.number(0));
    final after = word.offset(address, 8);
    word.fork(word.less(after, to), word.edge([after]), next.edge());
  }
}

/// The end of a collection as a service of its own, where its values have the
/// registers to themselves.
final class _Settler(PageServices pages, _Features features) extends _Settling {
  this : super(pages, features, _settleHeap);

  LirFunction build() {
    final entry = f.block(3), begin = f.block();
    final [before, youngOnly, chunksFull] = entry.parameters;
    full = chunksFull;
    heap = tally = entry.data(heapState);
    start = entry.read(heap, _start);
    end = entry.read(heap, _end);
    bottom = entry.offset(start, _work);
    entry.jump(begin);
    again = f.block();
    again.end = Return(again.number(2));
    _resize(_finishMoving(begin), before, youngOnly);
    return f.finish();
  }
}
