part of '../dartc_runtime.dart';

/// What follows once all that is live has its marks: how much the program may
/// use until the next collection, and where it finds that.
abstract base class _Settling(
  final PageServices pages,
  super.features,
  super.id,
) extends _Tracer {
  late final ValueId end;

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
    final read = b.add(LoadWord(heap, .word, _scanned));
    final marks = b.add(UnsignedDivideI64(marked, b.number(_granule)));
    final repeated = b.offset(b.sum(read, marks), _minimumWindow);
    final traced = reuse
        ? b.add(SubI64(marked, b.add(LoadWord(heap, .word, _untraced))))
        : marked;
    final root = b.add(
      F64ToSignedI64(
        .towardZero,
        b.add(SqrtF64(b.add(SignedI64ToF64(traced)))),
      ),
    );
    return b.larger(repeated, b.scaled(root, _rootScale));
  }

  void _resize(WordBlock drained, ValueId before, ValueId? youngOnly) {
    final due = f.block();
    var sized = f.block();
    final marked = drained.add(LoadWord(heap, .word, _old));
    final live = features.native
        ? drained.sum(marked, drained.add(LoadWord(heap, .word, _external)))
        : marked;
    final budget = _allowance(drained, marked);
    final wanted = drained.chunks(drained.sum(marked, budget), most: _reserve);
    final current = drained.distance(start, end);
    if (youngOnly == null) {
      drained.end = Jump(due.edge());
    } else {
      // Garbage never makes the arena grow. What young collections kept may
      // have died since, so trace all of it before asking for more.
      final kept = f.block(), trace = f.block();
      drained.end = Branch(youngOnly, kept.edge(), due.edge());
      final threshold = kept.add(LoadWord(heap, .word, _threshold));
      kept.end = Branch(
        kept.add(
          SelectI64(
            kept.less(live, threshold),
            kept.number(0),
            kept.less(current, wanted),
          ),
        ),
        trace.edge(),
        sized.edge(),
      );
      trace.write(heap, _threshold, trace.number(0));
      trace.end = Jump(again.edge());
    }
    final room = _spare(due, live, before, marked, budget);
    due.write(heap, _threshold, due.sum(live, room));
    due.end = Jump(sized.edge());

    sized.write(heap, _budget, budget);
    if (features.native) {
      final external = sized.add(LoadWord(heap, .word, _external));
      final more = sized.larger(sized.shiftedRight(external, 1), budget);
      final limit = sized.sum(external, more);
      sized.write(heap, _externalLimit, limit);
    }
    ValueId? given;
    var bytes = sized.larger(current, wanted);
    if (reuse) {
      (sized, bytes, given) = _share(sized, wanted, current, youngOnly!);
    }
    final finish = reuse ? f.block() : sized;
    if (reuse) {
      _clear(
        sized,
        sized.offset(start, _reserve),
        sized.number(_indexBytes),
        finish,
      );
    }
    final stop = finish.sum(start, bytes);
    if (pages.commit != null) finish.call(_extendHeap, [start, end, stop]);
    finish.write(heap, _end, stop);
    if (reuse) {
      finish.adds(heap, end);
      finish.write(heap, _top, finish.number(0));
      finish.write(heap, _spent, finish.number(0));
      finish.write(heap, _scan, start);
      finish.call(_gatherSpans, [given!]);
    } else {
      final cursor = finish.add(CallDirect(_nextHole, [start]));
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
    final died = b.add(SubI64(before, marked));
    final most = b.smaller(live, b.add(SubI64(live, died)));
    return b.larger(b.larger(b.shiftedRight(live, 1), most), budget);
  }

  /// Zeroes [bytes] from [from] on, ending [at], then goes to [next].
  void _clear(WordBlock at, ValueId from, ValueId bytes, WordBlock next) {
    if (reuse) {
      at.add(
        CallDirect(Declaration(library: 'libc', name: 'memset'), [
          from,
          at.number(0),
          bytes,
        ]),
      );
      at.end = Jump(next.edge());
      return;
    }
    final to = at.add(AddI64(from, bytes));
    // The region consists of a positive whole number of words.
    final word = f.block(1);
    at.end = Jump(word.edge([from]));
    final address = word.parameters.single;
    word.add(StoreWord(address, word.number(0), .word));
    final after = word.offset(address, 8);
    word.end = Branch(
      word.add(SignedLessI64(after, to)),
      word.edge([after]),
      next.edge(),
    );
  }
}
