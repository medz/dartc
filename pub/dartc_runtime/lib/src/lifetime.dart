part of '../dartc_runtime.dart';

/// A native registration owes one call until its release.
/// A Dart delivery is optional and only becomes available to the event loop.
const _nextAttachment = Declaration(
  library: 'dartc:runtime',
  name: 'popDelivery',
);
const closeResourcesAtExit = Declaration(
  library: 'dartc:runtime',
  name: 'shutdown',
);
const _liveReference = Declaration(
  library: 'dartc:runtime',
  name: 'liveReference',
);
const _releaseDue = Declaration(library: 'dartc:runtime', name: 'release');

const _waiting = 184, _deliveries = 192, _registered = 200;
// One word holds two independent 32-bit fields. At most one registration
// per two-word object fits in the reservation.
const _external = 208, _releasing = 216;
// How many external bytes make a full trace due.
const _externalLimit = 224;

extension on _Features {
  ValueId release(WordBlock b, int shutdown) =>
      b.add(CallDirect(_releaseDue, [b.number(shutdown)]));

  /// Where a registration has its words.
  ({int target, int action, int token, int external}) get registration {
    final fields = attachment!, native = fields.native!;
    return (
      target: heapFormat.offsetOf(fields.slots.first),
      action: heapFormat.offsetOf(native.callback),
      token: heapFormat.offsetOf(native.token),
      external: heapFormat.offsetOf(native.charge),
    );
  }

  /// The vectors need no growth or allocation during a collection.
  List<(int, int)> get vectors => [
    if (dartEvents) (_deliveries, _workEnd),
    if (native) (_registered, registrations),
  ];
}

extension on WordBlock {
  void append(ValueId heap, int slot, ValueId object) {
    final next = add(LoadWord(heap, .word, slot));
    add(StoreWord(next, object, .word));
    add(StoreWord(heap, offset(next, 8), .word, slot));
  }

  void retire(
    ValueId h,
    ValueId object,
    ValueId zero,
    int action,
    int target,
    int external,
  ) {
    final total = add(LoadWord(h, .word, _external));
    final size = add(LoadWord(object, .word, external));
    add(StoreWord(h, add(SubI64(total, size)), .word, _external));
    for (final offset in [action, target, external]) {
      add(StoreWord(object, zero, .word, offset));
    }
  }

  ValueId alive(ValueId address) =>
      add(CallDirect(_liveReference, [add(LoadWord(address, .word))]));

  ValueId weakSlot(ValueId object, ValueId descriptor, int i) =>
      add(AddI64(object, add(LoadWord(descriptor, .word32, 8 + i * 4))));
}

/// Constants outside the arena cannot be reclaimed by this collection.
LirFunction _checkReference({required bool moves}) {
  final f = WordBuilder(_liveReference);
  final b = f.block(1), check = f.block(), permanent = f.block();
  final value = b.parameters.single;
  final heap = b.add(DataAddress(heapState));
  final start = b.add(LoadWord(heap, .word, _start));
  final end = b.add(LoadWord(heap, .word, _end));
  b.end = Branch(b.contains(start, end, value), check.edge(), permanent.edge());
  permanent.end = Return(value);
  final prior = check.add(LoadWord(value, .byte, _color));
  final reached = check.add(
    EqualI64(prior, check.add(LoadWord(heap, .word, _epoch))),
  );
  final live = check.add(SelectI64(reached, value, check.number(0)));
  if (!moves) {
    check.end = Return(live);
    return f.finish();
  }
  final moved = f.block(), here = f.block();
  check.end = Branch(
    check.add(EqualI64(prior, check.number(255))),
    moved.edge(),
    here.edge(),
  );
  moved.end = Return(moved.read(value, 8));
  here.end = Return(live);
  return f.finish();
}

extension _Observing on _Tracer {
  Edge _observe(ValueId object, ValueId descriptor, Edge next) {
    final test = f.block(), keep = f.block();
    test.end = Branch(
      test.add(LoadWord(descriptor, .word32, 4)),
      keep.edge(),
      next,
    );
    _keep(keep, object).end = Jump(next);
    return test.edge();
  }
}

extension _Observations on _Collector {
  /// The vectors root registrations, never the watched values or detach keys.
  WordBlock _registrations(WordBlock done) {
    for (final (slot, base) in features.vectors) {
      final begin = f.block(), test = f.block(1), read = f.block();
      final limit = begin.add(LoadWord(heap, .word, slot));
      begin.end = Jump(test.edge([begin.offset(start, base)]));
      final p = test.parameters.single;
      test.end = Branch(
        test.add(SignedLessI64(p, limit)),
        read.edge(),
        done.edge(),
      );
      _visit(read, p, test.edge([read.offset(p, 8)]));
      done = begin;
    }
    return done;
  }

  WordBlock _observers(
    WordBlock done,
    void Function(WordBlock, ValueId, ValueId, ValueId, Edge) each,
  ) {
    final begin = f.block(), test = f.block(1), read = f.block();
    final stop = begin.offset(start, _workEnd);
    begin.end = Jump(test.edge([begin.add(LoadWord(heap, .word, _waiting))]));
    final p = test.parameters.single;
    test.end = Branch(
      test.add(SignedLessI64(p, stop)),
      read.edge(),
      done.edge(),
    );
    final object = read.add(LoadWord(p, .word));
    final plan = read.plan(object);
    final descriptor = read.details(plan, read.add(LoadWord(plan, .word32, 4)));
    final count = read.add(LoadWord(descriptor, .word32, 4));
    each(read, object, descriptor, count, test.edge([read.offset(p, 8)]));
    return begin;
  }

  /// Every return to the strong scan has at least one new mark. The next
  /// pass includes properties discovered while scanning those objects.
  WordBlock _resolve(WordBlock drain, WordBlock done) {
    var commit = _observers(done, _clearDead);
    if (features.native) {
      final release = f.block();
      features.release(release, 0);
      release.end = Jump(commit.edge());
      commit = release;
    }
    if (!features.conditional) return commit;
    final stable = f.block();
    final top = stable.add(LoadWord(heap, .word, _workTop));
    stable.end = Branch(
      stable.add(EqualI64(top, bottom)),
      commit.edge(),
      drain.edge(),
    );
    return _observers(stable, (b, object, descriptor, count, next) {
      final key = f.block(), value = f.block();
      b.end = Branch(b.add(EqualI64(count, b.number(2))), key.edge(), next);
      key.end = Branch(
        key.alive(key.weakSlot(object, descriptor, 0)),
        value.edge(),
        next,
      );
      _visit(value, value.weakSlot(object, descriptor, 1), next, young: true);
    });
  }

  void _clearDead(
    WordBlock b,
    ValueId object,
    ValueId descriptor,
    ValueId count,
    Edge next,
  ) {
    final first = b.weakSlot(object, descriptor, 0);
    final before = b.add(LoadWord(first, .word));
    final live = b.add(CallDirect(_liveReference, [before]));
    b.write(first, 0, live);
    var other = next;
    if (features.conditional) {
      final property = f.block(), expired = f.block();
      property.end = Branch(live, next, expired.edge());
      expired.write(
        expired.weakSlot(object, descriptor, 1),
        0,
        expired.number(0),
      );
      expired.end = Jump(next);
      other = property.edge();
    }
    if (features.attachment != null || features.dartEvents) {
      final attachment = f.block(), kind = f.block();
      kind.end = Branch(
        kind.add(EqualI64(count, kind.number(3))),
        attachment.edge(),
        other,
      );
      other = kind.edge();
      final key = attachment.weakSlot(object, descriptor, 1);
      final owner = attachment.weakSlot(object, descriptor, 2);
      final receiver = attachment.alive(owner);
      attachment.write(key, 0, attachment.alive(key));
      attachment.write(owner, 0, receiver);
      if (features.dartEvents) {
        final offer = f.block();
        final lost = attachment.add(
          SelectI64(live, attachment.number(0), before),
        );
        final deliver = attachment.add(
          SelectI64(lost, receiver, attachment.number(0)),
        );
        attachment.end = Branch(deliver, offer.edge(), next);
        offer.append(heap, _deliveries, object);
        offer.end = Jump(next);
      } else {
        attachment.end = Jump(next);
      }
    }
    b.end = Branch(b.add(EqualI64(count, b.number(1))), next, other);
  }
}

Iterable<LirFunction> _lifetimeServices(_Features features) sync* {
  if (features.weak) yield _checkReference(moves: features.plan.moves);
  if (features.native) yield _settle(features);
  for (final id in features.entries) {
    if (id != registerResource &&
        id != _nextAttachment &&
        id != closeResourcesAtExit &&
        id != runningFinalizer &&
        id != accountExternal) {
      continue;
    }
    final f = WordBuilder(id);
    final b = f.block(id == registerResource || id == accountExternal ? 1 : 0);
    final h = b.add(DataAddress(heapState));
    final zero = b.number(0);
    if (id == _nextAttachment) {
      final take = f.block(), empty = f.block();
      final base = b.add(LoadWord(h, .word, _start));
      final top = b.add(LoadWord(h, .word, _deliveries));
      b.end = Branch(
        b.add(SignedLessI64(b.offset(base, _workEnd), top)),
        take.edge(),
        empty.edge(),
      );
      final slot = take.offset(top, -8);
      take.write(h, _deliveries, slot);
      take.end = Return(take.add(LoadReference(slot, 0)));
      empty.end = Return(zero);
    } else if (id == runningFinalizer) {
      b.end = Return(b.add(LoadWord(h, .word32, _releasing)));
    } else {
      if (id == registerResource) {
        b.append(h, _registered, b.parameters.single);
      } else if (id == accountExternal) {
        final old = b.add(LoadWord(h, .word, _external));
        final total = b.add(AddI64(old, b.parameters.single));
        b.write(h, _external, total);
        final due = f.block(), kept = f.block();
        final limit = b.add(LoadWord(h, .word, _externalLimit));
        b.end = Branch(
          b.add(SignedLessI64(limit, total)),
          due.edge(),
          kept.edge(),
        );
        // The next object finds no space, and then the threshold.
        due.write(h, _threshold, due.number(0));
        final cursor = due.add(LoadWord(h, .word, _cursor));
        due.write(h, _limit, cursor);
        due.end = Jump(kept.edge());
        kept.end = Return(kept.number(0));
        yield f.finish();
        continue;
      }
      b.end = Return(
        id == closeResourcesAtExit && features.native
            ? features.release(b, 1)
            : zero,
      );
    }
    yield f.finish(
      signature: id == _nextAttachment
          ? _returnsReference
          : const CallSignature(),
    );
  }
}

/// Sweep registrations in order. Release unreachable targets or close
/// everything at shutdown. Only this path may call back into native code.
LirFunction _settle(_Features features) {
  final f = WordBuilder(_releaseDue);
  final b = f.block(1);
  final (:target, :action, :token, :external) = features.registration;
  final test = f.block(2), read = f.block(), active = f.block();
  final check = f.block(), keep = f.block();
  final consume = f.block(), done = f.block();
  final h = b.add(DataAddress(heapState));
  final zero = b.number(0);
  final last = b.add(LoadWord(h, .word, _registered));
  final start = b.add(LoadWord(h, .word, _start));
  final first = b.offset(start, features.registrations);
  b.end = Jump(test.edge([first, first]));
  final [at, dest] = test.parameters;
  final more = test.add(SignedLessI64(at, last));
  test.end = Branch(more, read.edge(), done.edge());
  final object = read.add(LoadWord(at, .word));
  final next = read.offset(at, 8);
  final skip = test.edge([next, dest]);
  final address = read.add(LoadWord(object, .word, action));
  final watched = read.add(LoadWord(object, .word, target));
  final attached = read.add(SelectI64(address, watched, zero));
  read.end = Branch(attached, active.edge(), skip);
  active.end = Branch(b.parameters.single, consume.edge(), check.edge());
  final reachable = check.add(CallDirect(_liveReference, [watched]));
  check.end = Branch(reachable, keep.edge(), consume.edge());
  keep.write(object, target, reachable);
  keep.write(dest, 0, object);
  keep.end = Jump(test.edge([next, keep.offset(dest, 8)]));
  final argument = consume.add(LoadWord(object, .word, token));
  consume.retire(h, object, zero, action, target, external);
  consume.add(StoreWord(h, consume.number(1), .word32, _releasing));
  consume.add(CallAddress(address, [argument]));
  consume.add(StoreWord(h, zero, .word32, _releasing));
  consume.end = Jump(skip);
  done.write(h, _registered, dest);
  done.end = Return(zero);
  return f.finish();
}
