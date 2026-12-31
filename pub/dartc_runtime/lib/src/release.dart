part of '../dartc_runtime.dart';

/// Takes an array, its tag, a larger count, the bytes to keep, by how many bits
/// a count is shifted to give bytes, and whether to release an array that does
/// not grow where it is. Gives an array of that count, whose references beyond
/// those kept are null.
///
/// What was allocated last grows where it is, as far as the grant has room.
/// The marks of an array that a collection found do not cover what it would
/// add, so such a one moves.
///
/// It keeps the array across the allocation, which the [FrameUses] of a
/// [HeapPlan] have to include. So it is compiled before the other services.
LirFunction growingService() {
  final f = WordBuilder(growStorage);
  final entry = f.block(6), young = f.block(), last = f.block();
  final here = f.block(), clear = f.block(), same = f.block();
  final moved = f.block(), dead = f.block(), done = f.block();
  final [array, tag, count, used, shift, releases] = entry.parameters;
  void unless(WordBlock b, ValueId moves, WordBlock next) =>
      b.branch(moves, moved, next);
  ValueId endOf(WordBlock b, ValueId count) => b.sum(
    array,
    b.alignedBytes(b.shiftedLeft(count, shift), header: heapFormat.payload),
  );

  unless(entry, entry.load(array, .byte, _color), young);
  final old = young.read(array, heapFormat.count);
  final end = endOf(young, old);
  final heap = young.data(heapState);
  final cursor = young.read(heap, _cursor);
  young.branch(young.equal(end, cursor), last, moved);
  final limit = last.read(heap, _limit);
  final room = last.add(
    ShiftRightByI64(last.distance(end, limit), shift, signed: true),
  );
  final added = last.distance(old, count);
  unless(last, last.less(room, added), here);

  final after = endOf(here, count);
  here.write(heap, _cursor, after);
  here.write(array, heapFormat.count, count);
  here.branch(shift, clear, same);
  clear.call(fillBytes, [end, clear.number(0), clear.distance(end, after)]);
  clear.jump(same);
  same.end = Return(array);

  final (filled, other) = _allocateArray(f, moved, tag, count, shift);
  filled.call(moveBytes, [
    filled.offset(other, heapFormat.payload),
    filled.offset(array, heapFormat.payload),
    used,
  ]);
  filled.branch(releases, dead, done);
  dead.call(releaseStorage, [array]);
  dead.jump(done);
  done.end = Return(other);
  return f.finish(
    signature: const CallSignature(references: {0}, returnsReference: true),
  );
}

/// A new array of [count] in the block that follows [block]. It holds
/// references if [shift] is not zero.
(WordBlock, ValueId) _allocateArray(
  WordBuilder f,
  WordBlock block,
  ValueId tag,
  ValueId count,
  ValueId shift,
) {
  final bytes = f.block(), references = f.block(), next = f.block(1);
  block.branch(shift, references, bytes);
  for (final (b, service) in [
    (bytes, allocateUnset),
    (references, allocateReferences),
  ]) {
    final other = b.add(
      CallDirect(
        service,
        [count, tag],
        collects: true,
        signature: _returnsReference,
      ),
    );
    b.jump(next, [other]);
  }
  return (next, next.parameters.single);
}

/// The highest [marks] of a word, moved so that they end with that of the byte
/// [at] from the start of the heap.
ValueId _endingAt(WordBlock b, ValueId marks, ValueId at) =>
    b.shiftedLeft(marks, b.turned(b.shiftedRight(at, 3)));

/// Gives back what an array holds before a collection finds that it is dead.
/// Its header stays, for a stale root may still name it, and says that there
/// are no elements.
///
/// Only a marked array takes part in anything: the next collection passes over
/// a fresh one, and one outside the arena has no color. The marks go from the
/// second word of them on, which leaves the header its own. No other granule
/// gets a mark: that would shorten a wide span, which has been handed out by
/// its bounds, to a narrow one, which the search by marks takes for unused.
/// And threads that trace together take the first mark of an object for a sign
/// that another of them has it.
///
/// A part of the array may still be on the work stack, whose entry then finds
/// no end. Until it is taken nothing live may get this storage, whose mark would
/// pass for that end. It does not: what such an array leaves is wide, and wide
/// spans are only gathered at the end of a collection.
LirFunction _releaseArray(_Features features) {
  final f = WordBuilder(releaseStorage);
  final entry = f.block(1), done = f.block();
  final array = entry.parameters.single;
  done.end = Return(done.number(0));
  if (features.plan._rootless || !features.inline) {
    entry.jump(done);
    return f.finish();
  }
  final old = f.block(), wide = f.block();
  entry.branch(entry.load(array, .byte, _color), old, done);
  final layout = old.plan(array);
  final stride = old.load(
    old.details(layout, old.load(layout, .word32, 4)),
    .word32,
  );
  final count = old.read(array, heapFormat.count);
  final bytes = old.times(stride, count);
  old.write(array, heapFormat.count, old.number(0));
  final heap = old.data(heapState);
  void less(int slot, ValueId bytes) {
    final sum = old.read(heap, slot);
    old.write(heap, slot, old.minus(sum, bytes));
  }

  less(_old, bytes);
  if (features.plan.indexed) {
    final traced = old.equal(stride, old.number(8));
    less(_untraced, old.choose(traced, old.number(0), bytes));
  }

  final start = old.read(heap, _start);
  final first = old.distance(start, array);
  final last = old.offset(old.sum(first, bytes), heapFormat.payload - 1);
  final next = old.offset(old.shiftedRight(first, 9), 1);
  final to = old.shiftedRight(last, 9);
  old.branch(old.less(to, next), done, wide);
  final lines = wide.offset(start, features.plan.space.workStart - 8);
  final near = wide.minusProduct(lines, next, wide.number(8));
  final far = wide.minusProduct(lines, to, wide.number(8));
  // Only marks below that of the last byte are those of others.
  final below = wide.offset(_endingAt(wide, wide.number(1), last), -1);
  wide.write(far, 0, wide.both(wide.read(far, 0), below));
  // The next word stood for all between, where parts can be remembered. The
  // collector finds then that those have no end.
  final each = f.block(1), clear = f.block(), head = f.block();
  wide.jump(each, [far]);
  final p = each.parameters.single;
  each.branch(each.less(p, near), clear, head);
  final above = clear.offset(p, 8);
  clear.write(above, 0, clear.number(0));
  clear.jump(each, [above]);
  // The header may reach two granules into the word.
  final header = _endingAt(head, head.number(3 << 62), first);
  head.write(near, 0, head.either(head.read(near, 0), header));
  head.jump(done);
  return f.finish();
}
