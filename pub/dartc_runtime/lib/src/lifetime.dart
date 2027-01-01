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

const _waiting = heapWaiting, _deliveries = 192, _registered = 200;
// One word holds two independent 32-bit fields. At most one registration
// per two-word object fits in the reservation.
const _external = heapExternal, _releasing = 216;
// How many external bytes make a full trace due.
const _externalLimit = heapExternalLimit;

/// No program holds as many bytes elsewhere.
const _mostExternal = 1 << 49;

extension on _Features {
  ValueId release(WordBlock b, int shutdown) =>
      b.call(_releaseDue, [b.number(shutdown)]);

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
    if (dartEvents) (_deliveries, plan.space.workEnd),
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
  final heap = b.data(heapState);
  final start = b.read(heap, _start);
  final end = b.read(heap, _end);
  b.branch(b.contains(start, end, value), check, permanent);
  permanent.end = Return(value);
  final prior = check.load(value, .byte, _color);
  final reached = check.equal(prior, check.read(heap, _epoch));
  final live = check.choose(reached, value, check.number(0));
  if (!moves) {
    check.end = Return(live);
    return f.finish();
  }
  final moved = f.block(), here = f.block();
  check.branch(check.equal(prior, check.number(255)), moved, here);
  moved.end = Return(moved.read(value, 8));
  here.end = Return(live);
  return f.finish();
}

extension _Observing on _Tracer {
  Edge _observe(ValueId object, ValueId descriptor, Edge next) {
    final test = f.block(), keep = f.block();
    test.fork(test.load(descriptor, .word32, 4), keep.edge(), next);
    _keep(keep, object).end = Jump(next);
    return test.edge();
  }
}

extension _Observations on _Collector {
  /// The vectors root registrations, never the watched values or detach keys.
  WordBlock _registrations(WordBlock done) {
    for (final (slot, base) in features.vectors) {
      final begin = f.block(), test = f.block(1), read = f.block();
      final limit = begin.read(heap, slot);
      begin.jump(test, [begin.offset(start, base)]);
      final p = test.parameters.single;
      test.branch(test.less(p, limit), read, done);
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
    final stop = begin.offset(start, space.workEnd);
    begin.jump(test, [begin.read(heap, _waiting)]);
    final p = test.parameters.single;
    test.branch(test.less(p, stop), read, done);
    final object = read.read(p, 0);
    final plan = read.plan(object);
    final descriptor = read.details(plan, read.load(plan, .word32, 4));
    final count = read.load(descriptor, .word32, 4);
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
      release.jump(commit);
      commit = release;
    }
    if (!features.conditional) return commit;
    final stable = f.block();
    final top = stable.read(heap, _workTop);
    stable.branch(stable.equal(top, bottom), commit, drain);
    return _observers(stable, (b, object, descriptor, count, next) {
      final key = f.block(), value = f.block();
      b.fork(b.equal(count, b.number(2)), key.edge(), next);
      key.fork(
        key.alive(key.weakSlot(object, descriptor, 0)),
        value.edge(),
        next,
      );
      final slot = value.weakSlot(object, descriptor, 1);
      if (!features.plan.moves) {
        _visit(value, slot, next);
        return;
      }
      // What is new gets another place, as the one element of a list does.
      final now = value.read(slot, 0);
      final live = value.call(_liveReference, [now]);
      final told = f.block(), lost = f.block(), found = f.block();
      value.branch(live, told, lost);
      // An entry without a value has zero.
      lost.fork(now, found.edge(), next);
      told.write(slot, 0, live);
      told.end = Jump(next);
      final above = found.read(heap, _workTop);
      found
        ..write(above, 0, found.offset(slot, 8))
        ..write(above, 8, found.offset(slot, 1))
        ..write(heap, _workTop, found.offset(above, 16))
        ..end = Jump(next);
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
    final before = b.read(first, 0);
    final live = b.call(_liveReference, [before]);
    b.write(first, 0, live);
    var other = next;
    if (features.conditional) {
      final property = f.block(), expired = f.block();
      property.fork(live, next, expired.edge());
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
      kind.fork(kind.equal(count, kind.number(3)), attachment.edge(), other);
      other = kind.edge();
      final key = attachment.weakSlot(object, descriptor, 1);
      final owner = attachment.weakSlot(object, descriptor, 2);
      final receiver = attachment.alive(owner);
      attachment.write(key, 0, attachment.alive(key));
      attachment.write(owner, 0, receiver);
      if (features.dartEvents) {
        final offer = f.block();
        final lost = attachment.choose(live, attachment.number(0), before);
        final deliver = attachment.choose(lost, receiver, attachment.number(0));
        attachment.fork(deliver, offer.edge(), next);
        offer.append(heap, _deliveries, object);
        offer.end = Jump(next);
      } else {
        attachment.end = Jump(next);
      }
    }
    b.fork(b.equal(count, b.number(1)), next, other);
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
    final h = b.data(heapState);
    final zero = b.number(0);
    if (id == _nextAttachment) {
      final take = f.block(), empty = f.block();
      final base = b.read(h, _start);
      final top = b.read(h, _deliveries);
      b.branch(
        b.less(b.offset(base, features.plan.space.workEnd), top),
        take,
        empty,
      );
      final slot = take.offset(top, -8);
      take.write(h, _deliveries, slot);
      take.end = Return(take.add(LoadReference(slot, 0)));
      empty.end = Return(zero);
    } else if (id == runningFinalizer) {
      b.end = Return(b.load(h, .word32, _releasing));
    } else {
      if (id == registerResource) {
        b.append(h, _registered, b.parameters.single);
      } else if (id == accountExternal) {
        final old = b.read(h, _external);
        final total = b.sum(old, b.parameters.single);
        b.write(h, _external, total);
        final due = f.block(), kept = f.block();
        final limit = b.read(h, _externalLimit);
        b.branch(b.less(limit, total), due, kept);
        // The next object finds no space, and then the threshold.
        due.write(h, _threshold, due.number(0));
        // More than there can be says that a peak is over.
        final rest = due.distance(total, due.number(_mostExternal));
        due.write(h, _needed, due.smaller(due.read(h, _needed), rest));
        final cursor = due.read(h, _cursor);
        due.write(h, _limit, cursor);
        due.jump(kept);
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
  final h = b.data(heapState);
  final zero = b.number(0);
  final last = b.read(h, _registered);
  final start = b.read(h, _start);
  final first = b.offset(start, features.registrations);
  b.jump(test, [first, first]);
  final [at, dest] = test.parameters;
  final more = test.less(at, last);
  test.branch(more, read, done);
  final object = read.read(at, 0);
  final next = read.offset(at, 8);
  final skip = test.edge([next, dest]);
  final address = read.read(object, action);
  final watched = read.read(object, target);
  final attached = read.choose(address, watched, zero);
  read.fork(attached, active.edge(), skip);
  active.branch(b.parameters.single, consume, check);
  final reachable = check.call(_liveReference, [watched]);
  check.branch(reachable, keep, consume);
  keep.write(object, target, reachable);
  keep.write(dest, 0, object);
  keep.jump(test, [next, keep.offset(dest, 8)]);
  final argument = consume.read(object, token);
  consume.retire(h, object, zero, action, target, external);
  consume.store(h, consume.number(1), .word32, _releasing);
  consume.add(CallAddress(address, [argument]));
  consume.store(h, zero, .word32, _releasing);
  consume.end = Jump(skip);
  done.write(h, _registered, dest);
  done.end = Return(zero);
  return f.finish();
}
