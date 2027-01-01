part of '../dartc_runtime.dart';

/// What follows once all that is live has its marks: how much the program may
/// use until the next collection, and where it finds that. A program whose new
/// objects go into chunks has `lib/dart/settling.dart` for it.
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
    final repeated = b.offset(b.sum(read, marks), _minimumWindow);
    final traced = reuse ? b.minus(marked, b.read(heap, _untraced)) : marked;
    final root = b.add(
      F64ToSignedI64(
        .towardZero,
        b.add(SqrtF64(b.add(SignedI64ToF64(traced)))),
      ),
    );
    return b.larger(repeated, b.scaled(root, 1 << 12));
  }

  /// Lets the program take half as much elsewhere again, or its [budget], before
  /// a full collection is due.
  void _limitExternal(WordBlock b, ValueId budget) {
    final external = b.read(heap, _external);
    final more = b.larger(b.shiftedRight(external, 1), budget);
    b.write(heap, _externalLimit, b.sum(external, more));
  }

  void _resize(WordBlock drained, ValueId before, ValueId? youngOnly) {
    final due = f.block();
    var sized = f.block();
    final marked = drained.read(heap, _old);
    final live = features.native
        ? drained.sum(marked, drained.read(heap, _external))
        : marked;
    final budget = _allowance(drained, marked);
    final both = drained.sum(marked, budget);
    final wanted = drained.chunks(both, most: space.objects);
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
          kept.number(0),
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
    due.jump(sized);

    sized.write(heap, heapBudget, budget);
    if (features.native) _limitExternal(sized, budget);
    ValueId? given;
    var bytes = sized.larger(current, wanted);
    if (reuse) {
      (sized, bytes, given) = _share(sized, wanted, current, youngOnly!);
    }
    final finish = reuse ? f.block() : sized;
    if (reuse) {
      _clear(
        sized,
        sized.offset(start, space.objects),
        sized.number(space._indexBytes),
        finish,
      );
    }
    final stop = finish.sum(start, bytes);
    if (pages.commit != null) finish.call(_extendHeap, [start, end, stop]);
    finish.write(heap, _end, stop);
    if (reuse) {
      finish.adds(heap, end);
      finish.write(heap, heapRows, finish.number(0));
      finish.write(heap, heapSpent, finish.number(0));
      finish.write(heap, _scan, start);
      finish.call(gatherSpans, [given!]);
    } else {
      final cursor = finish.call(_nextHole, [start]);
      if (everyAllocation) {
        finish.write(heap, _limit, cursor);
      }
    }
    finish.end = Return(youngOnly ?? finish.number(0));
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
