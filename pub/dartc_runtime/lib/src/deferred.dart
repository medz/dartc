part of '../dartc_runtime.dart';

const _survivor = (library: 'dartc:runtime', name: 'survivor');

/// Clear a reference exactly when its heap object was not marked. Image
/// objects and values outside the arena have no life cycle in this arena.
LirFunction _survivingValue() {
  final f = WordBuilder(_survivor);
  final entry = f.block(1), check = f.block(), aligned = f.block();
  final mark = f.block(), keep = f.block();
  final value = entry.parameters.single;
  final heap = entry.add(DataAddress(heapState));
  final start = entry.add(LoadWord(heap, .word, _start));
  entry.end = Branch(
    entry.add(SignedLessI64(value, start)),
    keep.edge(),
    check.edge(),
  );
  final end = check.add(LoadWord(heap, .word, _end));
  check.end = Branch(
    check.add(SignedLessI64(value, end)),
    aligned.edge(),
    keep.edge(),
  );
  aligned.end = Branch(aligned.remainder(value), keep.edge(), mark.edge());
  final index = mark.add(
    UnsignedDivideI64(mark.distance(start, value), mark.number(_granule)),
  );
  final address = mark.add(AddI64(mark.offset(start, _marks), index));
  final live = mark.add(LoadWord(address, .byte));
  mark.end = Return(mark.add(SelectI64(live, value, mark.number(0))));
  keep.end = Return(value);
  return f.finish();
}

extension _WeakEdges on _Collector {
  /// Every visited object contributes at most once, at the end opposite
  /// the strong work stack. Neither mutators nor objects carry work links.
  WordBlock _defer(ValueId object, ValueId extra, WordBlock next) {
    final check = f.block(), push = f.block();
    check.end = Branch(
      check.add(LoadWord(extra, .word32, 4)),
      push.edge(),
      next.edge(),
    );
    final top = push.add(LoadWord(heap, .word, _weakTop));
    final item = push.offset(top, -8);
    push.add(StoreWord(item, object, .word));
    push.add(StoreWord(heap, item, .word, _weakTop));
    push.end = Jump(next.edge());
    return check;
  }

  /// An Expando value is strong only if the key is live. Repeat the pass
  /// only when it has marked a previously unmarked object. The heap is
  /// finite and no mark is cleared until the next collection.
  WordBlock _settle(WordBlock drain, WordBlock done) {
    final clear = _scanWeak(done, conditional: false);
    if (!features.conditional) return clear;
    final again = f.block();
    final top = again.add(LoadWord(heap, .word, _workTop));
    again.end = Branch(
      again.add(SubI64(top, bottom)),
      drain.edge(),
      clear.edge(),
    );
    return _scanWeak(again, conditional: true);
  }

  WordBlock _scanWeak(WordBlock done, {required bool conditional}) {
    final entry = f.block(), loop = f.block(1), process = f.block();
    final end = entry.offset(start, _pendingArea);
    entry.end = Jump(loop.edge([entry.add(LoadWord(heap, .word, _weakTop))]));
    final p = loop.parameters.single;
    loop.end = Branch(
      loop.add(SignedLessI64(p, end)),
      process.edge(),
      done.edge(),
    );
    final object = process.add(LoadWord(p, .word));
    final plan = process.plan(object);
    final count = process.add(LoadWord(plan, .word32, 4));
    final extra = process.details(plan, count);
    final length = process.add(LoadWord(extra, .word32, 4));
    final next = loop.edge([process.offset(p, 8)]);
    final pair = process.add(EqualI64(length, process.number(2)));
    final key = _weakField(process, object, extra, 0);
    final target = process.add(LoadWord(key, .word));
    if (conditional) {
      final test = f.block(), follow = f.block();
      process.end = Branch(pair, test.edge(), next);
      test.end = Branch(
        test.add(CallDirect(_survivor, [target])),
        follow.edge(),
        next,
      );
      _visit(follow, _weakField(follow, object, extra, 1), next);
    } else {
      final live = process.add(CallDirect(_survivor, [target]));
      process.add(StoreWord(key, live, .word));
      final property = f.block(), clear = f.block();
      final other = features.attachments != null
          ? _attachment(object, extra, length, target, live, next).edge()
          : next;
      process.end = Branch(pair, property.edge(), other);
      property.end = Branch(live, next, clear.edge());
      clear.add(
        StoreWord(_weakField(clear, object, extra, 1), clear.number(0), .word),
      );
      clear.end = Jump(next);
    }
    return entry;
  }

  ValueId _weakField(WordBlock b, ValueId object, ValueId extra, int index) =>
      b.add(AddI64(object, b.add(LoadWord(extra, .word32, 8 + 4 * index))));

  /// Losing the detach key or finalizer is independent of losing the
  /// target. Only the first live-to-dead transition can schedule delivery.
  WordBlock _attachment(
    ValueId object,
    ValueId extra,
    ValueId length,
    ValueId before,
    ValueId now,
    Edge next,
  ) {
    final entry = f.block(), clear = f.block();
    entry.end = Branch(
      entry.add(EqualI64(length, entry.number(3))),
      clear.edge(),
      next,
    );
    ValueId retain(int index) {
      final at = _weakField(clear, object, extra, index);
      final value = clear.add(LoadWord(at, .word));
      final result = clear.add(CallDirect(_survivor, [value]));
      clear.add(StoreWord(at, result, .word));
      return result;
    }

    retain(1);
    final owner = retain(2);
    if (features.dartEvents) {
      final enqueue = f.block();
      final changed = clear.add(SubI64(before, now));
      final pending = clear.add(SelectI64(changed, owner, clear.number(0)));
      clear.end = Branch(pending, enqueue.edge(), next);
      enqueue.append(heap, start, _pendingArea, _pendingCount, object);
      enqueue.end = Jump(next);
    } else {
      clear.end = Jump(next);
    }
    return entry;
  }
}
