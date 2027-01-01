part of '../dartc_runtime.dart';

/// Marks what is live without moving it. The first call maps the heap.
///
/// Marks stay set after a collection, so marked objects are old. A young
/// collection marks what the stack's safepoints and the remembered objects
/// name, then what newly marked objects name, and never enters an old
/// object: the barrier remembers an old object a reference was stored into.
/// A full collection flips the color. It is due once young collections have
/// added half as much as lived after the last one, or up to as much where
/// that one found little garbage. Marking an object marks what it covers too,
/// and allocation takes only the space between.
///
/// Garbage never makes the arena grow, and the budget between collections
/// pays for what each of them reads again. Only references into the current
/// isolate's arena are candidates for marking.
final class _Collector(
  PageServices pages,
  final String anchor,
  _Features features,
  final FeatureSpace? modules,
  final MarkingThreads? threads,
) extends _Settling {
  this : super(pages, features, _collectGarbage);

  HeapRoots get roots => features.plan.roots;
  final FrameUses frames = features.plan.frames ?? FrameUses.all();

  late final ValueId color;

  /// How many chunks this collection empties.
  late final ValueId chunks;

  /// What was granted since the last collection where new objects went.
  late final ValueId gone;

  LirFunction build() {
    final entry = f.block();
    final arena = _Arena(
      f,
      entry,
      pages,
      features.mapped,
      handsOn: features.plan.handsOn,
    );
    if (features.plan._rootless) {
      final (ready, _) = arena.reissue(entry.number(0));
      ready.end = Return(ready.number(0));
      return f.finish();
    }
    heap = tally = arena.heap;
    start = arena.start;
    _open(arena.opened, arena.address);
    again = arena.prior;
    final young = moves ? _settleChunks(again) : again;
    end = young.read(heap, _end);
    final whole = f.block(), walk = f.block();
    low = young.wordIndex(start, end);
    bottom = young.offset(start, space.workStart);
    final old = young.read(heap, _old);
    var threshold = young.read(heap, _threshold);
    // Bound retained garbage even when the old generation stops growing.
    if (reuse) {
      final spent = moves ? gone : young.read(heap, heapSpent);
      final charge = young.divided(spent, young.number(8));
      threshold = young.minus(threshold, charge);
      // Zero would let an object that moves ask for another collection.
      if (moves) threshold = young.either(threshold, young.number(1));
      young.write(heap, _threshold, threshold);
    }
    final live = features.native
        ? young.sum(old, young.read(heap, _external))
        : old;
    var youngOnly = everyAllocation ? null : young.less(live, threshold);
    if (moves) {
      // What is new moves before anything else is traced again.
      youngOnly = young.choose(chunks, young.number(1), youngOnly!);
      _spend(young);
    }
    young.end = youngOnly == null
        ? Jump(whole.edge())
        : Branch(youngOnly, walk.edge(), whole.edge());

    _forget(whole, walk);
    walk.write(heap, _scanned, walk.number(0));
    color = walk.read(heap, _epoch);
    if (features.plan.counted) {
      final count = walk.read(heap, _collections);
      walk.write(heap, _collections, walk.offset(count, 1));
    }
    markedHeader = walk.offset(walk.scaled(color, 256), 1);
    if (features.weak) {
      walk.write(heap, _waiting, walk.offset(start, space.workEnd));
    }
    late final setup = f.block();
    _walk(walk, () => _globals(_registrations(setup)));
    final drained = f.block();
    lines = setup.offset(bottom, -8);
    if (!features.constantPlan) layouts = setup.data(heapLayouts);
    if (threads != null) {
      _allowAlone(setup);
    } else if (moves) {
      setup.write(heap, _alone, setup.number(-1 >>> 1));
    }
    setup.end = Jump((moves ? _call(drained) : _drain(drained)).edge());
    if (moves) {
      _settleMoved(drained, old, youngOnly!);
    } else {
      _resize(drained, old, youngOnly);
    }
    return f.finish();
  }

  /// Takes all marks away before a full collection.
  void _forget(WordBlock whole, WordBlock walk) {
    // A bitmap byte covers eight granules, or _granule words.
    final size = whole.divided(low, whole.number(_granule));
    final lowStart = whole.minus(bottom, size);
    // Surviving headers carry the preceding color. Fresh headers
    // have neither color, including when an old address was reused.
    final prior = whole.read(heap, _epoch);
    whole.write(heap, _epoch, whole.minus(whole.number(3), prior));
    _clear(whole, lowStart, size, walk);
    whole.write(heap, _old, whole.number(0));
    if (reuse) whole.write(heap, _untraced, whole.number(0));
    // Marking everything from the roots needs no remembered objects.
    whole.write(heap, _workTop, bottom);
  }

  void _open(WordBlock mapped, ValueId block) {
    final last = mapped.offset(block, _chunk);
    if (pages.commit case final commit?) {
      if (reuse) {
        mapped.call(commit, [
          mapped.offset(block, space.objects),
          mapped.number(
            space._nooks - space.objects + space.objects ~/ _nook * 4,
          ),
          mapped.number(3),
        ]);
      }
      mapped.call(_extendHeap, [block, block, last]);
    }
    mapped.grant(heap, block);
    // Collecting before every allocation keeps the limit at the cursor.
    mapped.write(
      heap,
      _limit,
      everyAllocation
          ? block
          : stressesCollector
          ? mapped.offset(block, 256)
          : last,
    );
    mapped.write(heap, _end, last);
    mapped.write(heap, _epoch, mapped.number(1));
    if (reuse) {
      mapped.write(heap, heapSpent, mapped.number(_chunk));
    }
    mapped.write(heap, _workTop, mapped.offset(block, space.workStart));
    for (final (slot, base) in features.vectors) {
      mapped.write(heap, slot, mapped.offset(block, base));
    }
    final chunk = mapped.number(_chunk);
    mapped.write(heap, heapBudget, chunk);
    mapped.end = Return(mapped.number(0));
  }

  /// Has `lib/dart/marking.dart` visit what the work stack leads to.
  WordBlock _call(WordBlock done) {
    final begin = f.block();
    begin.call(_markAll, [
      begin.number(min(threads?.most ?? _mostTracers, _mostTracers)),
      begin.number(_tracerBytes(features.plan)),
    ]);
    begin.jump(features.weak ? _resolve(begin, done) : done);
    return begin;
  }

  /// Pops objects off the work stack and visits their reference fields
  /// until it is empty. A popped object is newly marked, and then its lines
  /// are marked and its bytes counted, or remembered, and then it leaves the
  /// list.
  WordBlock _drain(WordBlock done) {
    final begin = f.block(), drain = f.block(1), empty = f.block();
    final pop = f.block(), scan = f.block(2);
    final plain = f.block(), remembered = f.block();
    // The top of the work stack stays in a register for the whole trace.
    begin.jump(drain, [begin.read(heap, _workTop)]);
    final pending = drain.parameters.single;
    drain.branch(drain.minus(pending, bottom), pop, empty);
    empty.write(heap, _workTop, bottom);
    empty.end = Jump((features.weak ? _resolve(begin, done) : done).edge());
    final popped = pop.offset(pending, -8);
    final last = pop.read(popped, 0);
    if (features.inline) {
      final elements = _elements(scan, drain, popped, last);
      pop.fork(
        pop.both(last, pop.number(1)),
        elements.edge(),
        scan.edge([last, popped]),
      );
    } else {
      pop.jump(scan, [last, popped]);
    }
    final [object, top] = scan.parameters;
    final layout = features.constantPlan ? null : scan.plan(object, layouts);
    final count = features.arity == null
        ? scan.load(layout!, .word32, 4)
        : scan.number(features.arity!);
    final extra = features.inline || features.weak
        ? scan.details(layout!, count)
        : null;
    final stride = features.inline ? scan.load(extra!, .word32) : null;
    // Marking has armed every new arrival. Only a remembered owner
    // can already be on the stack when a young collection begins.
    scan.branch(scan.load(object, .byte, _armed), plain, remembered);
    remembered.store(object, remembered.number(1), .byte, _armed);
    final (counted, extent) = _extent(remembered, object, layout, stride);
    _count(counted, _scanned, extent);

    final fields = features.arity == 0 ? drain : f.block(1);
    var rest = fields;
    if (stride != null) rest = _postpone(object, stride, rest);
    final next = features.weak
        ? _observe(object, extra!, rest.edge([top]))
        : rest.edge([top]);
    counted.end = Jump(next);
    _cover(
      threads == null ? plain : _shared(plain, object, top, drain, empty),
      object,
      layout,
      stride,
      next,
    );
    if (features.arity != 0) {
      _references(fields, object, layout, count, extra, drain, scan);
    }
    return begin;
  }

  /// Says how much this collection marks alone. The next search for space
  /// begins where it tells, so nothing needs the place until then.
  void _allowAlone(WordBlock b) {
    final used = _traceable(b);
    final roots = b.distance(bottom, b.read(heap, _workTop));
    final most = b.offset(used, _aloneBytes);
    final waiting = b.scaled(roots, _rootBytes ~/ 8);
    final alone = b.minus(most, waiting);
    // No other thread helps to move objects.
    b.write(
      heap,
      _alone,
      moves ? b.sum(alone, b.shiftedLeft(chunks, b.number(40))) : alone,
    );
  }

  /// The bytes of the marked objects without those that hold no references.
  ValueId _traceable(WordBlock b) =>
      b.minus(b.read(heap, _old), b.read(heap, _untraced));

  /// Goes on in the block that this gives until there is enough left to do for
  /// other threads. They may take the [object] with all that is on the stack.
  WordBlock _shared(
    WordBlock plain,
    ValueId object,
    ValueId top,
    WordBlock drain,
    WordBlock empty,
  ) {
    final share = f.block()..cold = true, alone = f.block();
    final used = _traceable(plain), limit = plain.read(heap, _alone);
    plain.branch(plain.less(limit, used), share, alone);
    share.write(top, 0, object);
    final above = share.offset(top, 8);
    share.fork(
      share.call(shareTrace, [
        above,
        share.number(min(threads!.most ?? _mostTracers, _mostTracers)),
        share.number(_tracerBytes(features.plan)),
      ]),
      empty.edge(),
      drain.edge([above]),
    );
    return alone;
  }

  void _references(
    WordBlock fields,
    ValueId object,
    ValueId? layout,
    ValueId count,
    ValueId? extra,
    WordBlock drain,
    WordBlock scan,
  ) {
    final top = fields.parameters.single;
    final suffix = features.suffix && features.width != null;
    if (features.arity == 1) {
      final address = suffix
          ? fields.offset(object, features.width! - 8)
          : fields.sum(object, fields.load(layout!, .word32, 8));
      // The last reference needs no pending work. Go on at the child.
      final (child, reference) = _mark(
        fields,
        address,
        drain.edge([top]),
        young: true,
      );
      child.jump(scan, [reference, top]);
      return;
    }
    final field = f.block(2), each = f.block();
    final limit = suffix ? count : extra ?? fields.details(layout!, count);
    final first = suffix ? fields.number(0) : fields.offset(layout!, 8);
    fields.jump(field, [first, top]);
    final [p, above] = field.parameters;
    field.fork(field.less(p, limit), each.edge(), drain.edge([above]));
    final address = suffix
        ? each.minus(
            each.offset(object, features.width! - 8),
            each.scaled(p, 8),
          )
        : each.sum(object, each.load(p, .word32));
    final following = each.offset(p, suffix ? 1 : 4);
    final (child, reference) = _mark(
      each,
      address,
      field.edge([following, above]),
      young: true,
    );
    final wait = f.block();
    child.fork(
      child.equal(following, limit),
      scan.edge([reference, above]),
      wait.edge(),
    );
    wait.write(above, 0, reference);
    wait.jump(field, [following, wait.offset(above, 8)]);
  }

  /// Counts the bytes of an object and records which granules it covers. A
  /// word has the marks of 64 of them, the first in its highest bit.
  void _cover(
    WordBlock plain,
    ValueId object,
    ValueId? layout,
    ValueId? stride,
    Edge next,
  ) {
    final (b, bytes) = _extent(plain, object, layout, stride, marks: true);
    _count(b, _old, bytes);
    final (:from, :to, :head, :foot) = _marks(b, object, bytes);
    void mark(WordBlock b, ValueId at, ValueId bits) =>
        b.write(at, 0, b.either(b.read(at, 0), bits));
    final one = f.block(), two = f.block(), inner = f.block();
    b.branch(b.equal(from, to), one, two);
    mark(one, _place(one, from), one.both(head, foot));
    one.end = Jump(next);
    final at = _place(two, from);
    mark(two, at, head);
    mark(two, _place(two, to), foot);
    final between = two.offset(two.distance(from, to), -1);
    two.fork(between, inner.edge(), next);
    // One word stands for all between the ends, however large the object.
    inner.write(at, -8, inner.offset(between, wideMark));
    inner.end = Jump(next);
  }

  /// Follows one element at a time to all it leads to. The stack then holds
  /// no more for a wide array than for a narrow one, and an object is read
  /// while it is still near.
  WordBlock _elements(
    WordBlock scan,
    WordBlock drain,
    ValueId popped,
    ValueId last,
  ) {
    final resume = f.block(), item = f.block(1), read = f.block();
    final top = resume.offset(popped, -8);
    final (next, end) = _endOfElements(resume, top);
    next.jump(item, [next.offset(last, -1)]);
    final p = item.parameters.single;
    item.fork(item.less(p, end), read.edge(), drain.edge([top]));
    final following = read.offset(p, 8);
    final (child, reference) = _mark(
      read,
      p,
      item.edge([following]),
      young: true,
    );
    child.write(popped, 0, child.offset(following, 1));
    child.jump(scan, [reference, child.offset(popped, 8)]);
    return resume;
  }

  /// Marks an unmarked object in the heap the first time, which leads to the
  /// block that this gives. If it is in a chunk it gets another place, unless a
  /// root names it.
  (WordBlock, ValueId) _mark(
    WordBlock at,
    ValueId address,
    Edge next, {
    required bool young,
  }) {
    final check = f.block(), marked = f.block();
    final reference = at.read(address, 0);
    final index = at.wordIndex(start, reference);
    final inside = at.below(index, low);
    if (moves && young) {
      // The marks lie closer together than the headers, and most are set.
      final bits = f.block();
      at.fork(inside, bits.edge(), next);
      final word = bits.read(
        bits.minusProduct(bottom, bits.shiftedRight(index, 6), bits.number(8)),
        -8,
      );
      bits.fork(
        bits.less(bits.shiftedLeft(word, index), bits.number(0)),
        next,
        check.edge(),
      );
    } else {
      at.fork(inside, check.edge(), next);
    }
    final prior = check.load(reference, .byte, _color);
    check.fork(check.equal(prior, color), next, marked.edge());
    if (!moves) {
      marked.store(reference, markedHeader, .word32, _armed);
      return (marked, reference);
    }
    final place = marked.advance(bottom, marked.shiftedRight(index, 12), 4);
    final pins = marked.load(place, .word32, space._nookPlace);
    if (!young) {
      final more = marked.sum(pins, marked.smaller(pins, marked.number(1)));
      marked.store(place, more, .word32, space._nookPlace);
      marked.store(reference, markedHeader, .half, _armed);
      return (marked, reference);
    }
    final move = f.block(), settled = f.block(1);
    marked.fork(pins, move.edge(), settled.edge([reference]));
    final now = move.call(moveObject, [address, reference]);
    move.fork(now, settled.edge([now]), next);
    final result = settled.parameters.single;
    settled.store(result, markedHeader, .half, _armed);
    return (settled, result);
  }

  /// Leaves an object that a root names on the work stack.
  void _visit(WordBlock at, ValueId address, Edge next, {bool young = false}) {
    final (push, reference) = _mark(at, address, next, young: young);
    _push(push.add, heap, reference);
    push.end = Jump(next);
  }
}
