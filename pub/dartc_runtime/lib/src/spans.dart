part of '../dartc_runtime.dart';

extension on WordBlock {
  void charge(ValueId heap, ValueId lo, ValueId hi) {
    final spent = add(LoadWord(heap, .word, _spent));
    add(StoreWord(heap, add(AddI64(spent, distance(lo, hi))), .word, _spent));
  }
}

/// All spans in a class have between 8^k and 8^(k+1)-1 lines.
LirFunction _bucket() {
  final f = WordBuilder(_bucketFor);
  final entry = f.block(1),
      test = f.block(2),
      step = f.block(),
      done = f.block();
  final first = entry.offset(entry.add(DataAddress(heapState)), _free);
  entry.end = Jump(test.edge([entry.parameters.single, first]));
  final [size, slot] = test.parameters;
  test.end = Branch(
    test.add(SignedLessI64(size, test.number(_radix * _lineBytes))),
    done.edge(),
    step.edge(),
  );
  step.end = Jump(
    test.edge([
      step.add(UnsignedDivideI64(size, step.number(_radix))),
      step.offset(slot, 8),
    ]),
  );
  done.end = Return(slot);
  return f.finish();
}

void _takeSpan(
  WordBuilder f,
  WordBlock entry,
  ValueId heap,
  ValueId n,
  Edge miss,
  WordBlock found,
) {
  final bucket = f.block(),
      search = f.block(1),
      head = f.block(),
      test = f.block(),
      pop = f.block();
  final top = entry.add(LoadWord(heap, .word, _top));
  entry.end = Branch(top, bucket.edge(), miss);
  final multi = f.block();
  final single = bucket.offset(heap, _free);
  bucket.end = Branch(
    bucket.add(SignedLessI64(n, bucket.number(_radix * _lineBytes))),
    search.edge([single]),
    multi.edge(),
  );
  final first = multi.add(CallDirect(_bucketFor, [n]));
  multi.end = Jump(search.edge([first]));
  final slot = search.parameters.single;
  search.end = Branch(search.add(SignedLessI64(top, slot)), miss, head.edge());
  final free = head.add(LoadWord(slot, .word));
  final next = search.edge([head.offset(slot, 8)]);
  head.end = Branch(free, test.edge(), next);
  final stop = test.add(LoadWord(free, .word, 8));
  test.end = Branch(
    test.add(SignedLessI64(test.distance(free, stop), n)),
    next,
    pop.edge(),
  );
  pop.add(StoreWord(slot, pop.add(LoadWord(free, .word)), .word));
  pop.end = Jump(found.edge([free, stop]));
}

/// Sweep in address order. Save each untouched run a wide request skips in
/// the first two free words of the run. It can then serve a smaller request
/// without another sweep. Collection discards that chain before first use.
LirFunction _refill() {
  final f = WordBuilder(_reuse);
  final entry = f.block(1);
  final sweep = f.block(1), read = f.block(), save = f.block();
  final found = f.block(2), none = f.block();
  final n = entry.parameters.single;
  final heap = entry.add(DataAddress(heapState));
  final scan = entry.add(LoadWord(heap, .word, _scan));
  final end = entry.add(LoadWord(heap, .word, _end));
  _takeSpan(f, entry, heap, n, sweep.edge([scan]), found);

  final at = sweep.parameters.single;
  sweep.end = Branch(
    sweep.add(SignedLessI64(at, end)),
    read.edge(),
    none.edge(),
  );
  final p = read.add(CallDirect(_nextHole, [at]));
  final q = read.add(LoadWord(heap, .word, _limit));
  read.add(StoreWord(heap, q, .word, _scan));
  final size = read.distance(p, q);
  final available = f.block();
  read.end = Branch(size, available.edge(), none.edge());
  available.end = Branch(
    available.add(SignedLessI64(size, n)),
    save.edge(),
    found.edge([p, q]),
  );
  final multi = f.block(), push = f.block(1);
  save.end = Branch(
    save.add(SignedLessI64(size, save.number(_radix * _lineBytes))),
    push.edge([save.offset(heap, _free)]),
    multi.edge(),
  );
  multi.end = Jump(
    push.edge([
      multi.add(CallDirect(_bucketFor, [size])),
    ]),
  );
  final slot = push.parameters.single;
  final top = push.add(LoadWord(heap, .word, _top));
  final higher = push.add(
    SelectI64(push.add(SignedLessI64(top, slot)), slot, top),
  );
  push.add(StoreWord(heap, higher, .word, _top));
  push.add(StoreWord(p, push.add(LoadWord(slot, .word)), .word));
  push.add(StoreWord(p, q, .word, 8));
  push.add(StoreWord(slot, p, .word));
  push.end = Jump(sweep.edge([q]));

  final [lo, hi] = found.parameters;
  found.add(StoreWord(heap, lo, .word, _cursor));
  found.charge(heap, lo, hi);
  found.add(StoreWord(heap, hi, .word, _limit));
  found.end = Return(found.number(1));
  none.end = Return(none.number(0));
  return f.finish();
}
