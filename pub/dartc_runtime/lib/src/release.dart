part of '../dartc_runtime.dart';

/// Gives back what an array holds before a collection finds that it is dead.
/// Its header stays, for a stale root may still name it, and says that there
/// are no elements.
///
/// Only a marked array takes part in anything: the next collection passes over
/// a fresh one, and one outside the arena has no color. The marks go from the
/// second word of them on, which leaves the header its own.
LirFunction _releaseArray(_Features features) {
  final f = WordBuilder(releaseStorage);
  final entry = f.block(1), done = f.block();
  final array = entry.parameters.single;
  done.end = Return(done.number(0));
  if (features.plan._rootless || !features.inline) {
    entry.end = Jump(done.edge());
    return f.finish();
  }
  final old = f.block(), wide = f.block();
  entry.end = Branch(
    entry.add(LoadWord(array, .byte, _color)),
    old.edge(),
    done.edge(),
  );
  final layout = old.plan(array);
  final stride = old.add(
    LoadWord(
      old.details(layout, old.add(LoadWord(layout, .word32, 4))),
      .word32,
    ),
  );
  final count = old.add(LoadWord(array, .word, heapFormat.count));
  final bytes = old.add(MulI64(stride, count));
  old.add(StoreWord(array, old.number(0), .word, heapFormat.count));
  final heap = old.add(DataAddress(heapState));
  void less(int slot, ValueId bytes) {
    final sum = old.add(LoadWord(heap, .word, slot));
    old.add(StoreWord(heap, old.add(SubI64(sum, bytes)), .word, slot));
  }

  less(_old, bytes);
  if (features.plan.indexed) {
    final traced = old.add(EqualI64(stride, old.number(8)));
    less(_untraced, old.add(SelectI64(traced, old.number(0), bytes)));
  }

  final start = old.add(LoadWord(heap, .word, _start));
  final first = old.distance(start, array);
  final last = old.offset(
    old.add(AddI64(first, bytes)),
    heapFormat.payload - 1,
  );
  final next = old.offset(old.shiftedRight(first, 9), 1);
  final to = old.shiftedRight(last, 9);
  old.end = Branch(old.add(SignedLessI64(to, next)), done.edge(), wide.edge());
  final lines = wide.offset(start, _work - 8);
  final near = wide.add(SubProductI64(lines, next, wide.number(8)));
  final far = wide.add(SubProductI64(lines, to, wide.number(8)));
  final foot = wide.add(
    ShiftLeftI64(
      wide.number(-1),
      wide.add(SubI64(wide.number(-1), wide.shiftedRight(last, 3))),
    ),
  );
  final kept = wide.add(
    AndI64(
      wide.add(LoadWord(far, .word)),
      wide.add(SubI64(wide.number(-1), foot)),
    ),
  );
  wide.add(StoreWord(far, kept, .word));
  // The word stood for all between the ends, unless it is the last one. The
  // header may reach two granules into it.
  final rest = wide.add(
    SelectI64(wide.add(EqualI64(near, far)), kept, wide.number(0)),
  );
  wide.add(StoreWord(near, wide.add(OrI64(rest, wide.number(3 << 62))), .word));
  wide.end = Jump(done.edge());
  return f.finish();
}
