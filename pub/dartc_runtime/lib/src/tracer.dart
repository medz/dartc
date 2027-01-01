part of '../dartc_runtime.dart';

/// What a thread needs to visit the objects that others lead to. A collection
/// does it alone in [_Collector]. With other threads `lib/dart/tracing.dart` does.
abstract base class _Tracer(final _Features features, Declaration id) {
  final f = WordBuilder(id);

  /// Where this thread counts the bytes that it found. The places are those in
  /// the heap's state.
  late final ValueId tally;
  late final ValueId heap, start, bottom;
  late final ValueId lines, layouts, low, markedHeader;

  HeapSpace get space => features.plan.space;
  bool get reuse => features.plan.indexed;
  bool get moves => features.plan.moves;

  void _count(WordBlock b, int slot, ValueId bytes) =>
      b.write(tally, slot, b.sum(b.read(tally, slot), bytes));

  /// The words of marks where an object begins and ends, and its marks in each.
  ({ValueId from, ValueId to, ValueId head, ValueId foot}) _marks(
    WordBlock b,
    ValueId object,
    ValueId bytes,
  ) {
    final first = b.distance(start, object);
    final last = b.offset(b.sum(first, bytes), -1);
    // A shift takes the place in the word from the low bits of its count.
    final ones = b.number(-1);
    return (
      head: b.add(
        ShiftRightByI64(ones, b.shiftedRight(first, 3), signed: false),
      ),
      foot: b.shiftedLeft(ones, b.turned(b.shiftedRight(last, 3))),
      from: b.shiftedRight(first, 9),
      to: b.shiftedRight(last, 9),
    );
  }

  ValueId _place(WordBlock b, ValueId word) =>
      b.minusProduct(lines, word, b.number(8));

  /// Keeps an object with weak references until all that is live has marks.
  WordBlock _keep(WordBlock b, ValueId object) {
    final slot = b.offset(b.read(heap, _waiting), -8);
    b.write(slot, 0, object);
    b.write(heap, _waiting, slot);
    return b;
  }

  /// The size of an object, in the block that follows.
  (WordBlock, ValueId) _extent(
    WordBlock b,
    ValueId object,
    ValueId? layout,
    ValueId? stride, {
    bool marks = false,
  }) {
    if (features.width case final width?) return (b, b.number(width));
    final fixed = b.load(layout!, .word32);
    if (stride == null) return (b, fixed);
    final array = f.block(), sized = f.block(1);
    b.fork(stride, array.edge(), sized.edge([fixed]));
    final count = array.read(object, heapFormat.count);
    final inline = array.times(stride, count);
    if (marks && reuse) {
      final sum = array.read(tally, _untraced);
      final traced = array.equal(stride, array.number(8));
      final more = array.choose(traced, array.number(0), inline);
      array.write(tally, _untraced, array.sum(sum, more));
    }
    array.jump(sized, [array.sum(fixed, inline)]);
    if (!moves) return (sized, sized.parameters.single);
    // A word for the former address follows if the hash comes from that.
    final former = sized.choose(
      sized.load(object, .byte, hashPlace),
      sized.number(8),
      sized.number(0),
    );
    return (sized, sized.sum(sized.parameters.single, former));
  }

  /// Where the elements end that wait on the work stack at [top], in the block
  /// that follows. The first time that a part is looked through which the
  /// program wrote to, it is no longer remembered. The second bit tells the
  /// address of a word that has the end from an end.
  (WordBlock, ValueId) _endOfElements(WordBlock b, ValueId top) {
    final end = b.read(top, 0);
    if (!features.parts) return (b, end);
    final part = f.block()..cold = true, next = f.block(1);
    b.fork(b.both(end, b.number(2)), part.edge(), next.edge([end]));
    final own = part.read(end, -2);
    part.write(end, -2, part.number(0));
    part.write(top, 0, own);
    part.jump(next, [own]);
    return (next, next.parameters.single);
  }

  /// Leaves the elements of an array on the work stack: where they end, and
  /// where the next one is with the lowest bit set.
  WordBlock _postpone(ValueId object, ValueId stride, WordBlock next) {
    final test = f.block(1), array = f.block();
    final top = test.parameters.single;
    test.fork(
      test.equal(stride, test.number(8)),
      array.edge(),
      next.edge([top]),
    );
    final count = array.read(object, heapFormat.count);
    final first = array.offset(object, heapFormat.payload);
    array.write(top, 0, array.advance(first, count, 8));
    array.write(top, 8, array.offset(first, 1));
    array.jump(next, [array.offset(top, 16)]);
    return test;
  }
}
