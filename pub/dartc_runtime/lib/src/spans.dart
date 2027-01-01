part of '../dartc_runtime.dart';

extension on WordBlock {
  /// The word with each bit of [word] turned over. A shift takes its lowest
  /// bits for 63 less those of [word].
  ValueId turned(ValueId word) => add(XorI64(word, number(-1)));

  void charge(ValueId heap, ValueId lo, ValueId hi) {
    final spent = add(LoadWord(heap, .word, heapSpent));
    add(StoreWord(heap, sum(spent, distance(lo, hi)), .word, heapSpent));
  }
}

/// Resume after the previous grant. Both bounds are word aligned.
LirFunction _hole(HeapSpace space) {
  final f = WordBuilder(_nextHole);
  final entry = f.block(1);
  final heap = entry.data(heapState);
  final start = entry.read(heap, _start);
  final end = entry.read(heap, _end);
  final at = entry.parameters.single;
  final (b, cursor, limit) = _emptyRun(f, space, entry, start, end, at);
  b.grant(heap, cursor);
  b.write(heap, _limit, limit);
  b.end = Return(cursor);
  return f.finish();
}

(WordBlock, ValueId, ValueId) _emptyRun(
  WordBuilder f,
  HeapSpace space,
  WordBlock entry,
  ValueId start,
  ValueId end,
  ValueId at,
) {
  final lines = entry.offset(start, space.workStart - 8);
  final stop = entry.minus(
    lines,
    entry.divided(entry.distance(start, end), entry.number(8 * _granule)),
  );
  final i = entry.divided(entry.distance(start, at), entry.number(_granule));
  final keep = entry.load(stop, .byte, 7);
  // Two free words followed by a busy one end both scans, even at capacity.
  entry.store(stop, entry.number(63), .byte, 7);
  final index = entry.scaled(entry.divided(i, entry.number(64)), 8);
  final base = entry.minus(lines, index);
  final offset = entry.minusProduct(i, index, entry.number(8));
  final scan = f.block(2), next = f.block(), test = f.block();
  final wide = f.block(), free = f.block();
  entry.jump(scan, [base, offset]);
  final ptr = scan.parameters.first;
  final word = scan.read(ptr, 0);
  // A start needs two clear bits. The last bit can continue into
  // the next bitmap word, which the end scan checks.
  final following = scan.shiftedLeft(word, scan.number(1));
  final busy = scan.either(word, following);
  final starts = scan.turned(busy);
  final bits = scan.shiftedLeft(starts, scan.parameters.last);
  scan.branch(bits, test, next);
  final inside = test.offset(word, -wideMark);
  test.branch(test.below(inside, test.number(wideMark ~/ 2)), wide, free);
  wide.jump(scan, [
    wide.minusProduct(ptr, inside, wide.number(8)),
    wide.number(0),
  ]);
  next.jump(scan, [next.offset(ptr, -8), next.number(0)]);
  final count = free.add(CountZerosI64(bits));
  final bit = free.sum(scan.parameters.last, count);
  final first = free.advance(bit, free.distance(ptr, lines), 8);
  // The first free bit belongs to this word. Only an empty suffix
  // needs a later word to find the end of the run.
  final rest = free.shiftedLeft(word, bit);
  final more = f.block(1);
  final b = f.block(2);
  free.fork(rest, b.edge([first, rest]), more.edge([ptr]));
  final p = more.offset(more.parameters.single, -8);
  final occupied = more.read(p, 0);
  final span = more.distance(p, lines);
  more.fork(occupied, b.edge([more.scaled(span, 8), occupied]), more.edge([p]));
  final endCount = b.add(CountZerosI64(b.parameters.last));
  final last = b.sum(b.parameters.first, endCount);
  b.store(stop, keep, .byte, 7);
  final cursor = b.advance(start, first, _granule);
  final to = b.advance(start, last, _granule);
  return (b, cursor, b.smaller(end, to));
}
