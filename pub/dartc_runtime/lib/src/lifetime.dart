part of '../dartc_runtime.dart';

/// The owner of a native registration owes one call until detach or release.
/// A Dart delivery is optional and only becomes available to the event loop.
const nextAttachment = (library: 'dartc:runtime', name: 'popDelivery');
const runningFinalizer = (library: 'dartc:runtime', name: 'insideRelease');
const closeResourcesAtExit = (library: 'dartc:runtime', name: 'shutdown');
const _liveReference = (library: 'dartc:runtime', name: 'liveReference');
const _releaseDue = (library: 'dartc:runtime', name: 'release');

const _waiting = 88, _deliveries = 96, _registered = 104;
// One word holds two independent 32-bit fields. At most one registration
// per two-word object fits in the reservation.
const _external = 112, _releasing = 120, _unkeyed = 124;

/// The first link is stable. Search the whole chain before reusing a
/// vacant link. Only a new, non-null association can grow the chain.
LirFunction propertyAccess({required bool write}) {
  final f = WordBuilder(write ? updateProperty : readProperty);
  final entry = f.block(write ? 3 : 2), loop = f.block(write ? 2 : 1);
  final read = f.block(), more = f.block(), hit = f.block(), end = f.block();
  final head = entry.parameters.first, key = entry.parameters[1];
  final zero = entry.number(0);
  entry.end = Jump(loop.edge([head, if (write) zero]));
  final p = loop.parameters.first;
  loop.end = Branch(p, read.edge(), end.edge());
  final nextAt = heapFormat.offsetOf(propertyEntry.next);
  final keyAt = heapFormat.offsetOf(propertyEntry.key);
  final valueAt = heapFormat.offsetOf(propertyEntry.value);
  final seen = read.add(LoadReference(p, keyAt));
  read.end = Branch(read.add(EqualI64(seen, key)), hit.edge(), more.edge());
  final next = more.add(LoadReference(p, nextAt));
  if (!write) {
    more.end = Jump(loop.edge([next]));
    hit.end = Return(hit.add(LoadReference(p, valueAt)));
    end.end = Return(zero);
    return f.finish(signature: propertyRead);
  }

  final empty = loop.parameters.last, value = entry.parameters.last;
  more.end = Jump(loop.edge([next, more.add(SelectI64(seen, empty, p))]));
  final store = f.block(1), miss = f.block(), grow = f.block();
  final mark = f.block(1), push = f.block(), done = f.block();
  hit.end = Jump(store.edge([p]));
  end.end = Branch(empty, store.edge([empty]), miss.edge());
  miss.end = Branch(value, grow.edge(), done.edge());
  final link = store.parameters.single;
  final index = store.add(SelectI64(value, key, zero));
  store.add(StoreWord(link, index, .word, keyAt));
  store.add(StoreWord(link, value, .word, valueAt));
  store.end = Jump(mark.edge([link]));

  final tag = grow.add(LoadWord(head, heapFormat.tagWidth, heapFormat.tag));
  final size = grow.number(heapFormat.allocationSize(3));
  final cell = grow.add(
    CallDirect(
      allocateObject,
      [tag, size],
      collects: true,
      signature: _returnsReference,
    ),
  );
  final tail = grow.add(LoadReference(head, nextAt));
  grow.add(StoreWord(cell, key, .word, keyAt));
  grow.add(StoreWord(cell, value, .word, valueAt));
  grow.add(StoreWord(cell, tail, .word, nextAt));
  grow.add(StoreWord(head, cell, .word, nextAt));
  grow.end = Jump(mark.edge([head]));

  final heap = mark.add(DataAddress(heapState));
  final barrier = writeBarrier(mark.add, heap, mark.parameters.single);
  mark.end = Branch(barrier.needed, push.edge(), done.edge());
  barrier.record(push.add);
  push.end = Jump(done.edge());
  done.end = Return(zero);
  return f.finish(signature: propertyUpdate);
}

/// Unlink every match, including entries already awaiting delivery.
/// A cleared owner cancels the event. No collection can interrupt the walk.
LirFunction eventRemoval() {
  final f = WordBuilder(detachEvents);
  final b = f.block(2), loop = f.block(1), visit = f.block();
  final unlink = f.block(), remember = f.block();
  final done = f.block();
  final [owner, key] = b.parameters;
  final zero = b.number(0);
  final heap = b.add(DataAddress(heapState));
  b.end = Jump(loop.edge([owner]));
  final prev = loop.parameters.single;
  final next = heapFormat.offsetOf(eventEntry.next);
  final item = loop.add(LoadReference(prev, next));
  loop.end = Branch(item, visit.edge(), done.edge());
  final token = visit.add(
    LoadReference(item, heapFormat.offsetOf(eventEntry.detach)),
  );
  visit.end = Branch(
    visit.add(EqualI64(token, key)),
    unlink.edge(),
    loop.edge([item]),
  );
  final tail = unlink.add(LoadReference(item, next));
  unlink.add(StoreWord(prev, tail, .word, next));
  for (final i in [
    eventEntry.next,
    eventEntry.token,
    eventEntry.target,
    eventEntry.detach,
    eventEntry.owner,
  ]) {
    unlink.add(StoreWord(item, zero, .word, heapFormat.offsetOf(i)));
  }
  final barrier = writeBarrier(unlink.add, heap, prev);
  final again = loop.edge([prev]);
  unlink.end = Branch(barrier.needed, remember.edge(), again);
  barrier.record(remember.add);
  remember.end = Jump(again);
  done.end = Return(zero);
  return f.finish(signature: const CallSignature(references: {0, 1}));
}

/// A closed command has a single zone. Each dispatch starts an event after
/// main returns. Remove its queue root before the callback can collect.
WordBlock deliverEvents(WordBuilder builder, WordBlock block) {
  final poll = builder.block(), check = builder.block(), run = builder.block();
  final done = builder.block();
  block.end = Jump(poll.edge());
  final entry = poll.add(
    CallDirect(
      nextAttachment,
      const [],
      signature: const CallSignature(returnsReference: true),
    ),
  );
  poll.end = Branch(entry, check.edge(), done.edge());
  final owner = check.add(
    LoadReference(entry, heapFormat.offsetOf(eventEntry.owner)),
  );
  check.end = Branch(owner, run.edge(), poll.edge());
  final callback = run.add(
    LoadWord(owner, .word, heapFormat.offsetOf(eventOwner.callback)),
  );
  final token = run.add(
    LoadReference(entry, heapFormat.offsetOf(eventEntry.token)),
  );
  run.add(CallAddress(callback, [token], collects: true));
  run.end = Jump(poll.edge());
  return done;
}

extension on _Features {
  ValueId release(WordBlock b, int shutdown) {
    final mode = b.number(shutdown);
    if (entries.contains(settleResources)) {
      final zero = b.number(0);
      return b.add(CallDirect(settleResources, [zero, zero, mode]));
    }
    return b.add(CallDirect(_releaseDue, [mode]));
  }

  /// Each entry represents a distinct object with at least two words.
  /// The vectors need no growth or allocation during a collection.
  List<(int, int)> get vectors => [
    if (dartEvents) (_deliveries, _workEnd),
    if (native) (_registered, mapped - _vectorBytes),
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

  void invoke(
    ValueId h,
    ValueId object,
    ValueId zero,
    ValueId address,
    int token,
  ) {
    final arg = add(LoadWord(object, .word, heapFormat.offsetOf(token)));
    add(StoreWord(h, number(1), .word32, _releasing));
    add(CallAddress(address, [arg]));
    add(StoreWord(h, zero, .word32, _releasing));
  }

  ValueId differentKey(
    WeakFields fields,
    ValueId object,
    ValueId owner,
    ValueId key,
  ) {
    final receiver = add(
      LoadWord(object, .word, heapFormat.offsetOf(fields.slots[2])),
    );
    final stored = add(
      LoadWord(object, .word, heapFormat.offsetOf(fields.slots[1])),
    );
    return add(OrI64(add(XorI64(receiver, owner)), add(XorI64(stored, key))));
  }

  /// Keep unkeyed registrations together. A displaced keyed entry
  /// moves to the tail of the retained region, never past the reader.
  ValueId partition(
    WeakFields fields,
    ValueId object,
    ValueId boundary,
    ValueId dest,
  ) {
    final key = add(
      LoadWord(object, .word, heapFormat.offsetOf(fields.slots[1])),
    );
    final slot = add(SelectI64(key, dest, boundary));
    add(StoreWord(dest, add(LoadWord(slot, .word)), .word));
    add(StoreWord(slot, object, .word));
    return add(SelectI64(key, boundary, offset(boundary, 8)));
  }

  ValueId alive(ValueId address) =>
      add(CallDirect(_liveReference, [add(LoadWord(address, .word))]));

  ValueId weakSlot(ValueId object, ValueId descriptor, int i) =>
      add(AddI64(object, add(LoadWord(descriptor, .word32, 8 + i * 4))));
}

/// Constants outside the arena cannot be reclaimed by this collection.
LirFunction _checkReference(bool reuse) {
  final f = WordBuilder(_liveReference);
  final b = f.block(1), check = f.block(), permanent = f.block();
  final value = b.parameters.single;
  final heap = b.add(DataAddress(heapState));
  final start = b.add(LoadWord(heap, .word, _start));
  final end = b.add(LoadWord(heap, .word, _end));
  b.end = Branch(
    b.contains(heap, start, end, value, reuse),
    check.edge(),
    permanent.edge(),
  );
  permanent.end = Return(value);
  final prior = check.add(LoadWord(value, .byte, _color));
  final reached = check.add(
    EqualI64(prior, check.add(LoadWord(heap, .word, _epoch))),
  );
  check.end = Return(check.add(SelectI64(reached, value, check.number(0))));
  return f.finish();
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

  WordBlock _observe(ValueId object, ValueId descriptor, WordBlock next) {
    final test = f.block(), keep = f.block();
    test.end = Branch(
      test.add(LoadWord(descriptor, .word32, 4)),
      keep.edge(),
      next.edge(),
    );
    final slot = keep.offset(keep.add(LoadWord(heap, .word, _waiting)), -8);
    keep.add(StoreWord(slot, object, .word));
    keep.add(StoreWord(heap, slot, .word, _waiting));
    keep.end = Jump(next.edge());
    return test;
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
      _visit(value, value.weakSlot(object, descriptor, 1), next);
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
    b.add(StoreWord(first, live, .word));
    var other = next;
    if (features.conditional) {
      final property = f.block(), expired = f.block();
      property.end = Branch(live, next, expired.edge());
      expired.add(
        StoreWord(
          expired.weakSlot(object, descriptor, 1),
          expired.number(0),
          .word,
        ),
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
      attachment.add(StoreWord(key, attachment.alive(key), .word));
      attachment.add(StoreWord(owner, receiver, .word));
      if (features.dartEvents) {
        final offer = f.block();
        final lost = attachment.add(SubI64(before, live));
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
  final reuse = features.plan.indexed;
  if (features.weak) yield _checkReference(reuse);
  if (features.native || features.entries.contains(settleResources)) {
    yield _settle(features);
  }
  for (final id in features.entries) {
    if (id != registerResource &&
        id != nextAttachment &&
        id != closeResourcesAtExit &&
        id != runningFinalizer &&
        id != accountExternal) {
      continue;
    }
    final f = WordBuilder(id);
    final b = f.block(id == registerResource || id == accountExternal ? 1 : 0);
    final h = b.add(DataAddress(heapState));
    final zero = b.number(0);
    if (id == nextAttachment) {
      final take = f.block(), empty = f.block();
      final base = b.add(LoadWord(h, .word, _start));
      final top = b.add(LoadWord(h, .word, _deliveries));
      b.end = Branch(
        b.add(SignedLessI64(b.offset(base, _workEnd), top)),
        take.edge(),
        empty.edge(),
      );
      final slot = take.offset(top, -8);
      take.add(StoreWord(h, slot, .word, _deliveries));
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
        b.add(StoreWord(h, total, .word, _external));
      }
      b.end = Return(
        id == closeResourcesAtExit && features.native
            ? features.release(b, 1)
            : zero,
      );
    }
    yield f.finish(
      signature: id == nextAttachment
          ? _returnsReference
          : const CallSignature(),
    );
  }
}

/// Sweep registrations in order. An owner and key select a detach.
/// Without an owner, release unreachable targets or close everything
/// at shutdown. Only the releasing path may call back into native code.
LirFunction _settle(_Features features) {
  final canDetach = features.entries.contains(settleResources);
  final f = WordBuilder(canDetach ? settleResources : _releaseDue);
  final b = f.block(canDetach ? 3 : 1);
  if (!features.native) {
    b.end = Return(b.number(0));
    return f.finish();
  }
  final fields = features.attachment!;
  final (:callback, :token, :charge) = fields.native!;
  final target = heapFormat.offsetOf(fields.slots.first);
  final action = heapFormat.offsetOf(callback);
  final external = heapFormat.offsetOf(charge);
  final test = f.block(canDetach ? 3 : 2), read = f.block();
  final active = f.block(), keep = f.block();
  final consume = f.block(), done = f.block();
  final h = b.add(DataAddress(heapState));
  final zero = b.number(0);
  final owner = canDetach ? b.parameters[0] : null;
  final last = b.add(LoadWord(h, .word, _registered));
  final start = b.add(LoadWord(h, .word, _start));
  final first = b.offset(start, features.mapped - _vectorBytes);
  var begin = first;
  if (owner != null) {
    final count = b.add(LoadWord(h, .word32, _unkeyed));
    begin = b.advance(first, b.add(SelectI64(owner, count, zero)), 8);
  }
  b.end = Jump(test.edge([begin, begin, if (canDetach) begin]));
  final [at, dest, ...] = test.parameters;
  final boundary = canDetach ? test.parameters.last : null;
  final more = test.add(SignedLessI64(at, last));
  test.end = Branch(more, read.edge(), done.edge());
  final object = read.add(LoadWord(at, .word));
  final next = read.offset(at, 8);
  final skip = test.edge([next, dest, ?boundary]);
  final address = read.add(LoadWord(object, .word, action));
  final watched = read.add(LoadWord(object, .word, target));
  final attached = read.add(SelectI64(address, watched, zero));
  read.end = Branch(attached, active.edge(), skip);

  final after = keep.offset(dest, 8);
  var trace = active;
  ValueId? prefix;
  if (owner != null) {
    final detach = f.block();
    trace = f.block();
    active.end = Branch(owner, detach.edge(), trace.edge());
    final different = detach.differentKey(
      fields,
      object,
      owner,
      b.parameters[1],
    );
    detach.end = Branch(different, keep.edge(), consume.edge());
    prefix = keep.partition(fields, object, boundary!, dest);
    final bytes = done.distance(first, boundary);
    final count = done.add(UnsignedDivideI64(bytes, done.number(8)));
    done.add(StoreWord(h, count, .word32, _unkeyed));
  }
  final check = f.block();
  trace.end = Branch(b.parameters.last, consume.edge(), check.edge());
  final reachable = check.add(CallDirect(_liveReference, [watched]));
  check.end = Branch(reachable, keep.edge(), consume.edge());
  if (owner == null) keep.add(StoreWord(dest, object, .word));
  keep.end = Jump(test.edge([next, after, ?prefix]));
  consume.retire(h, object, zero, action, target, external);
  final release = owner == null ? consume : f.block();
  if (owner != null) consume.end = Branch(owner, skip, release.edge());
  release.invoke(h, object, zero, address, token);
  release.end = Jump(skip);
  done.add(StoreWord(h, dest, .word, _registered));
  done.end = Return(zero);
  return f.finish();
}
