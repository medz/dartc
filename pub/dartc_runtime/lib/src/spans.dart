part of '../dartc_runtime.dart';

extension on WordBlock {
  void charge(ValueId heap, ValueId lo, ValueId hi) {
    final spent = add(LoadWord(heap, .word, _spent));
    add(StoreWord(heap, add(AddI64(spent, distance(lo, hi))), .word, _spent));
  }

  ValueId bucket(ValueId heap, ValueId bytes) {
    final row = add(
      SubI64(number(63 - _exactShift), add(CountZerosI64(bytes))),
    );
    final large = advance(offset(heap, _free + _exact), row, 8);
    final small = add(AddI64(offset(heap, _free), bytes));
    return add(
      SelectI64(add(SignedLessI64(bytes, number(_exact))), small, large),
    );
  }
}

/// Chains run from shortest to longest. For wide runs a third word points
/// to the last run of equal length. Insertion and lookup step over whole
/// groups, regardless of how many copies of a size are available.
void _position(
  WordBuilder f,
  WordBlock entry,
  ValueId slot,
  ValueId bytes,
  WordBlock done,
) {
  final group = f.block(1), test = f.block(), skip = f.block();
  entry.end = Jump(group.edge([slot]));
  final link = group.parameters.single;
  final run = group.add(LoadWord(link, .word));
  group.end = Branch(run, test.edge(), done.edge([link, run]));
  final length = test.distance(run, test.add(LoadWord(run, .word, 8)));
  test.end = Branch(
    test.add(SignedLessI64(length, bytes)),
    skip.edge(),
    done.edge([link, run]),
  );
  skip.end = Jump(group.edge([skip.add(LoadWord(run, .word, 16))]));
}

void _takeSpan(
  WordBuilder f,
  WordBlock entry,
  ValueId heap,
  ValueId n,
  Edge miss,
  WordBlock found,
) {
  final bucket = f.block(), selected = f.block(2), pop = f.block();
  final next = f.block(1), head = f.block();
  final top = entry.add(LoadWord(heap, .word, _top));
  entry.end = Branch(top, bucket.edge(), miss);
  final first = bucket.bucket(heap, n);
  final eligible = f.block();
  bucket.end = Branch(
    bucket.add(SignedLessI64(top, first)),
    miss,
    eligible.edge(),
  );
  _position(f, eligible, first, n, selected);
  final [link, run] = selected.parameters;
  selected.end = Branch(
    run,
    pop.edge(),
    next.edge([selected.offset(first, 8)]),
  );
  final slot = next.parameters.single;
  next.end = Branch(next.add(SignedLessI64(top, slot)), miss, head.edge());
  final free = head.add(LoadWord(slot, .word));
  head.end = Branch(
    free,
    selected.edge([slot, free]),
    next.edge([head.offset(slot, 8)]),
  );
  pop.add(StoreWord(link, pop.add(LoadWord(run, .word)), .word));
  pop.end = Jump(found.edge([run, pop.add(LoadWord(run, .word, 8))]));
}

void _insert(
  WordBuilder f,
  WordBlock save,
  ValueId heap,
  WordBlock search,
  WordBlock sweep,
) {
  final [begin, stop, resume] = save.parameters;
  final length = save.distance(begin, stop);
  final slot = save.bucket(heap, length);
  final top = save.add(LoadWord(heap, .word, _top));
  final higher = save.add(
    SelectI64(save.add(SignedLessI64(top, slot)), slot, top),
  );
  save.add(StoreWord(heap, higher, .word, _top));
  save.add(StoreWord(begin, stop, .word, 8));
  final small = f.block(), large = f.block(), push = f.block(2);
  save.end = Branch(
    save.add(SignedLessI64(length, save.number(_exact))),
    small.edge(),
    large.edge(),
  );
  small.end = Jump(push.edge([slot, small.add(LoadWord(slot, .word))]));
  final at = f.block(2),
      compare = f.block(),
      group = f.block(1),
      same = f.block();
  _position(f, large, slot, length, at);
  final [link, run] = at.parameters;
  at.end = Branch(run, compare.edge(), group.edge([begin]));
  final size = compare.distance(run, compare.add(LoadWord(run, .word, 8)));
  compare.end = Branch(
    compare.add(EqualI64(size, length)),
    same.edge(),
    group.edge([begin]),
  );
  same.end = Jump(group.edge([same.add(LoadWord(run, .word, 16))]));
  group.add(StoreWord(begin, group.parameters.single, .word, 16));
  group.end = Jump(push.edge([link, run]));
  final [where, successor] = push.parameters;
  push.add(StoreWord(begin, successor, .word));
  push.add(StoreWord(where, begin, .word));
  push.end = Branch(resume, search.edge(), sweep.edge([stop]));
}

/// Sweep in address order. Save each untouched run a wide request skips in
/// the first two free words of the run. It can then serve a smaller request
/// without another sweep. Collection discards that chain before first use.
LirFunction _refill() {
  final f = WordBuilder(_reuse);
  final entry = f.block(1);
  final search = f.block(), sweep = f.block(1), find = f.block();
  final tail = f.block(), save = f.block(3);
  final found = f.block(2);
  final n = entry.parameters.single;
  final heap = entry.add(DataAddress(heapState));
  final scan = entry.add(LoadWord(heap, .word, _scan));
  final start = entry.add(LoadWord(heap, .word, _start));
  final end = entry.add(LoadWord(heap, .word, _end));
  // A zero request starts a new sweep. The old cursor has expired.
  final cursor = entry.add(LoadWord(heap, .word, _cursor));
  final limit = entry.add(LoadWord(heap, .word, _limit));
  final unused = entry.distance(cursor, limit);
  entry.end = Branch(
    entry.add(
      SelectI64(
        entry.add(SignedLessI64(unused, entry.number(_granule))),
        entry.number(0),
        n,
      ),
    ),
    tail.edge(),
    search.edge(),
  );
  tail.charge(heap, limit, cursor);
  tail.end = Jump(save.edge([cursor, limit, tail.number(1)]));
  _takeSpan(f, search, heap, n, sweep.edge([scan]), found);

  final at = sweep.parameters.single;
  sweep.end = Branch(
    sweep.add(SignedLessI64(at, end)),
    find.edge(),
    found.edge([end, end]),
  );
  final (read, p, q) = _emptyRun(f, find, start, end, at, extend: true);
  read.add(StoreWord(heap, q, .word, _scan));
  final size = read.distance(p, q);
  final available = f.block();
  read.end = Branch(size, available.edge(), found.edge([end, end]));
  available.end = Branch(
    available.add(SignedLessI64(size, n)),
    save.edge([p, q, available.number(0)]),
    found.edge([p, q]),
  );
  _insert(f, save, heap, search, sweep);

  final [lo, hi] = found.parameters;
  found.grant(heap, lo);
  found.charge(heap, lo, hi);
  found.add(StoreWord(heap, hi, .word, _limit));
  found.end = Return(found.distance(lo, hi));
  return f.finish();
}
