part of '../dartc_runtime.dart';

/// What a thread needs to visit the objects that others lead to. A collection
/// does it alone in [_Collector], and with other threads in [_SharedTracer].
abstract base class _Tracer(final _Features features, Declaration id) {
  final f = WordBuilder(id);

  /// Where this thread counts the bytes that it found. The places are those in
  /// the heap's state.
  late final ValueId tally;
  late final ValueId heap, start, bottom;
  late final ValueId lines, layouts, low, markedHeader;

  bool get reuse => features.plan.indexed;
  bool get moves => features.plan.moves;

  void _count(WordBlock b, int slot, ValueId bytes) =>
      b.write(tally, slot, b.add(AddI64(b.read(tally, slot), bytes)));

  /// The words of marks where an object begins and ends, and its marks in each.
  ({ValueId from, ValueId to, ValueId head, ValueId foot}) _marks(
    WordBlock b,
    ValueId object,
    ValueId bytes,
  ) {
    final first = b.distance(start, object);
    final last = b.offset(b.add(AddI64(first, bytes)), -1);
    // A shift takes the place in the word from the low bits of its count.
    final ones = b.number(-1);
    return (
      head: b.add(
        ShiftRightByI64(ones, b.shiftedRight(first, 3), signed: false),
      ),
      foot: b.add(ShiftLeftI64(ones, b.turned(b.shiftedRight(last, 3)))),
      from: b.shiftedRight(first, 9),
      to: b.shiftedRight(last, 9),
    );
  }

  ValueId _place(WordBlock b, ValueId word) =>
      b.add(SubProductI64(lines, word, b.number(8)));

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
    final fixed = b.add(LoadWord(layout!, .word32));
    if (stride == null) return (b, fixed);
    final array = f.block(), sized = f.block(1);
    b.end = Branch(stride, array.edge(), sized.edge([fixed]));
    final count = array.add(LoadWord(object, .word, heapFormat.count));
    final inline = array.add(MulI64(stride, count));
    if (marks && reuse) {
      final sum = array.add(LoadWord(tally, .word, _untraced));
      final traced = array.add(EqualI64(stride, array.number(8)));
      final more = array.add(SelectI64(traced, array.number(0), inline));
      array.add(
        StoreWord(tally, array.add(AddI64(sum, more)), .word, _untraced),
      );
    }
    array.end = Jump(sized.edge([array.add(AddI64(fixed, inline))]));
    if (!moves) return (sized, sized.parameters.single);
    // A word for the former address follows if the hash comes from that.
    final former = sized.add(
      SelectI64(
        sized.add(LoadWord(object, .byte, _hashPlace)),
        sized.number(8),
        sized.number(0),
      ),
    );
    return (sized, sized.sum(sized.parameters.single, former));
  }

  /// Where the elements end that wait on the work stack at [top], in the block
  /// that follows. The first time that a part is looked through which the
  /// program wrote to, it is no longer remembered.
  (WordBlock, ValueId) _endOfElements(WordBlock b, ValueId top) {
    final end = b.read(top, 0);
    if (!features.parts) return (b, end);
    final part = f.block()..cold = true, next = f.block(1);
    b.end = Branch(
      b.add(AndI64(end, b.number(_ends))),
      part.edge(),
      next.edge([end]),
    );
    final own = part.read(end, -_ends);
    part.write(end, -_ends, part.number(0));
    if (moves) _count(part, _scanned, part.number(_part));
    part.write(top, 0, own);
    part.end = Jump(next.edge([own]));
    return (next, next.parameters.single);
  }

  /// Leaves the elements of an array on the work stack: where they end, and
  /// where the next one is with the lowest bit set.
  WordBlock _postpone(ValueId object, ValueId stride, WordBlock next) {
    final test = f.block(1), array = f.block();
    final top = test.parameters.single;
    test.end = Branch(
      test.add(EqualI64(stride, test.number(8))),
      array.edge(),
      next.edge([top]),
    );
    final count = array.add(LoadWord(object, .word, heapFormat.count));
    final first = array.offset(object, heapFormat.payload);
    array.add(StoreWord(top, array.advance(first, count, 8), .word));
    array.add(StoreWord(top, array.offset(first, 1), .word, 8));
    array.end = Jump(next.edge([array.offset(top, 16)]));
    return test;
  }
}
