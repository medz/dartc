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
  _Features features, {
  final MarkingThreads? threads,
}) extends _Settling {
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
    end = young.add(LoadWord(heap, .word, _end));
    final whole = f.block(), walk = f.block();
    low = young.wordIndex(start, end);
    bottom = young.offset(start, _work);
    final old = young.add(LoadWord(heap, .word, _old));
    var threshold = young.add(LoadWord(heap, .word, _threshold));
    // Bound retained garbage even when the old generation stops growing.
    if (reuse) {
      final spent = moves ? gone : young.read(heap, _spent);
      final charge = young.add(UnsignedDivideI64(spent, young.number(8)));
      threshold = young.add(SubI64(threshold, charge));
      // Zero would let an object that moves ask for another collection.
      if (moves) threshold = young.add(OrI64(threshold, young.number(1)));
      young.add(StoreWord(heap, threshold, .word, _threshold));
    }
    final live = features.native
        ? young.add(AddI64(old, young.add(LoadWord(heap, .word, _external))))
        : old;
    var youngOnly = everyAllocation
        ? null
        : young.add(SignedLessI64(live, threshold));
    if (moves) {
      // What is new moves before anything else is traced again.
      youngOnly = young.add(SelectI64(chunks, young.number(1), youngOnly!));
      _spend(young);
    }
    young.end = youngOnly == null
        ? Jump(whole.edge())
        : Branch(youngOnly, walk.edge(), whole.edge());

    _forget(whole, walk);
    walk.add(StoreWord(heap, walk.number(0), .word, _scanned));
    color = walk.add(LoadWord(heap, .word, _epoch));
    if (features.plan.counted) {
      final count = walk.add(LoadWord(heap, .word, _collections));
      walk.add(StoreWord(heap, walk.offset(count, 1), .word, _collections));
    }
    markedHeader = walk.offset(walk.scaled(color, 256), 1);
    if (features.weak) {
      walk.add(StoreWord(heap, walk.offset(start, _workEnd), .word, _waiting));
    }
    late final setup = f.block();
    _walk(walk, () => _globals(_registrations(setup)));
    final drained = f.block();
    lines = setup.offset(bottom, -8);
    if (!features.constantPlan) layouts = setup.add(DataAddress(heapLayouts));
    if (threads != null) _allowAlone(setup);
    setup.end = Jump(_drain(drained).edge());
    if (moves) {
      final young = drained.call(_settleHeap, [old, youngOnly!, full]);
      final anew = drained.less(drained.number(1), young), done = f.block();
      drained.end = Branch(anew, again.edge(), done.edge());
      done.end = Return(young);
    } else {
      _resize(drained, old, youngOnly);
    }
    return f.finish();
  }

  /// Takes all marks away before a full collection.
  void _forget(WordBlock whole, WordBlock walk) {
    // A bitmap byte covers eight granules, or _granule words.
    final size = whole.add(UnsignedDivideI64(low, whole.number(_granule)));
    final lowStart = whole.add(SubI64(bottom, size));
    // Surviving headers carry the preceding color. Fresh headers
    // have neither color, including when an old address was reused.
    final prior = whole.add(LoadWord(heap, .word, _epoch));
    whole.add(
      StoreWord(heap, whole.add(SubI64(whole.number(3), prior)), .word, _epoch),
    );
    _clear(whole, lowStart, size, walk);
    whole.add(StoreWord(heap, whole.number(0), .word, _old));
    if (reuse) whole.add(StoreWord(heap, whole.number(0), .word, _untraced));
    // Marking everything from the roots needs no remembered objects.
    whole.add(StoreWord(heap, bottom, .word, _workTop));
  }

  void _open(WordBlock mapped, ValueId block) {
    final last = mapped.offset(block, _chunk);
    if (pages.commit case final commit?) {
      if (reuse) {
        mapped.call(commit, [
          mapped.offset(block, _reserve),
          mapped.number(_nooks + _reserve ~/ _nook * 4 - _reserve),
          mapped.number(3),
        ]);
      }
      mapped.call(_extendHeap, [block, block, last]);
    }
    mapped.grant(heap, block);
    // Collecting before every allocation keeps the limit at the cursor.
    mapped.add(StoreWord(heap, everyAllocation ? block : last, .word, _limit));
    mapped.add(StoreWord(heap, last, .word, _end));
    mapped.add(StoreWord(heap, mapped.number(1), .word, _epoch));
    if (reuse) {
      mapped.add(StoreWord(heap, mapped.number(_chunk), .word, _spent));
    }
    mapped.add(StoreWord(heap, mapped.offset(block, _work), .word, _workTop));
    for (final (slot, base) in features.vectors) {
      mapped.add(StoreWord(heap, mapped.offset(block, base), .word, slot));
    }
    final chunk = mapped.number(_chunk);
    mapped.add(StoreWord(heap, chunk, .word, _budget));
    mapped.end = Return(mapped.number(0));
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
    begin.end = Jump(drain.edge([begin.add(LoadWord(heap, .word, _workTop))]));
    final pending = drain.parameters.single;
    drain.end = Branch(
      drain.add(SubI64(pending, bottom)),
      pop.edge(),
      empty.edge(),
    );
    empty.add(StoreWord(heap, bottom, .word, _workTop));
    empty.end = Jump((features.weak ? _resolve(begin, done) : done).edge());
    final popped = pop.offset(pending, -8);
    final last = pop.add(LoadWord(popped, .word));
    if (features.inline) {
      final elements = _elements(scan, drain, popped, last);
      pop.end = Branch(
        pop.add(AndI64(last, pop.number(1))),
        elements.edge(),
        scan.edge([last, popped]),
      );
    } else {
      pop.end = Jump(scan.edge([last, popped]));
    }
    final [object, top] = scan.parameters;
    final layout = features.constantPlan ? null : scan.plan(object, layouts);
    final count = features.arity == null
        ? scan.add(LoadWord(layout!, .word32, 4))
        : scan.number(features.arity!);
    final extra = features.inline || features.weak
        ? scan.details(layout!, count)
        : null;
    final stride = features.inline ? scan.add(LoadWord(extra!, .word32)) : null;
    // Marking has armed every new arrival. Only a remembered owner
    // can already be on the stack when a young collection begins.
    scan.end = Branch(
      scan.add(LoadWord(object, .byte, _armed)),
      plain.edge(),
      remembered.edge(),
    );
    remembered.add(StoreWord(object, remembered.number(1), .byte, _armed));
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
    final alone = b.add(SubI64(most, waiting));
    // No other thread helps to move objects.
    b.write(
      heap,
      _alone,
      moves ? b.sum(alone, b.add(ShiftLeftI64(chunks, b.number(40)))) : alone,
    );
  }

  /// The bytes of the marked objects without those that hold no references.
  ValueId _traceable(WordBlock b) =>
      b.add(SubI64(b.read(heap, _old), b.read(heap, _untraced)));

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
    plain.end = Branch(
      plain.add(SignedLessI64(limit, used)),
      share.edge(),
      alone.edge(),
    );
    share.write(top, 0, object);
    final above = share.offset(top, 8);
    share.end = Branch(
      share.call(_shareTrace, [above]),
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
          : fields.add(
              AddI64(object, fields.add(LoadWord(layout!, .word32, 8))),
            );
      // The last reference needs no pending work. Go on at the child.
      final (child, reference) = _mark(
        fields,
        address,
        drain.edge([top]),
        young: true,
      );
      child.end = Jump(scan.edge([reference, top]));
      return;
    }
    final field = f.block(2), each = f.block();
    final limit = suffix ? count : extra ?? fields.details(layout!, count);
    final first = suffix ? fields.number(0) : fields.offset(layout!, 8);
    fields.end = Jump(field.edge([first, top]));
    final [p, above] = field.parameters;
    field.end = Branch(
      field.add(SignedLessI64(p, limit)),
      each.edge(),
      drain.edge([above]),
    );
    final address = suffix
        ? each.add(
            SubI64(each.offset(object, features.width! - 8), each.scaled(p, 8)),
          )
        : each.add(AddI64(object, each.add(LoadWord(p, .word32))));
    final following = each.offset(p, suffix ? 1 : 4);
    final (child, reference) = _mark(
      each,
      address,
      field.edge([following, above]),
      young: true,
    );
    final wait = f.block();
    child.end = Branch(
      child.add(EqualI64(following, limit)),
      scan.edge([reference, above]),
      wait.edge(),
    );
    wait.add(StoreWord(above, reference, .word));
    wait.end = Jump(field.edge([following, wait.offset(above, 8)]));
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
    void mark(WordBlock b, ValueId at, ValueId bits) => b.add(
      StoreWord(at, b.add(OrI64(b.add(LoadWord(at, .word)), bits)), .word),
    );
    final one = f.block(), two = f.block(), inner = f.block();
    b.end = Branch(b.add(EqualI64(from, to)), one.edge(), two.edge());
    mark(one, _place(one, from), one.add(AndI64(head, foot)));
    one.end = Jump(next);
    final at = _place(two, from);
    mark(two, at, head);
    mark(two, _place(two, to), foot);
    final between = two.offset(two.distance(from, to), -1);
    two.end = Branch(between, inner.edge(), next);
    // One word stands for all between the ends, however large the object.
    inner.add(StoreWord(at, inner.offset(between, _wideMark), .word, -8));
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
    next.end = Jump(item.edge([next.offset(last, -1)]));
    final p = item.parameters.single;
    item.end = Branch(
      item.add(SignedLessI64(p, end)),
      read.edge(),
      drain.edge([top]),
    );
    final following = read.offset(p, 8);
    final (child, reference) = _mark(
      read,
      p,
      item.edge([following]),
      young: true,
    );
    child.add(StoreWord(popped, child.offset(following, 1), .word));
    child.end = Jump(scan.edge([reference, child.offset(popped, 8)]));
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
    final reference = at.add(LoadWord(address, .word));
    final index = at.wordIndex(start, reference);
    final inside = at.add(UnsignedLessI64(index, low));
    if (moves && young) {
      // The marks lie closer together than the headers, and most are set.
      final bits = f.block();
      at.end = Branch(inside, bits.edge(), next);
      final word = bits.read(
        bits.add(
          SubProductI64(bottom, bits.shiftedRight(index, 6), bits.number(8)),
        ),
        -8,
      );
      bits.end = Branch(
        bits.add(
          SignedLessI64(bits.add(ShiftLeftI64(word, index)), bits.number(0)),
        ),
        next,
        check.edge(),
      );
    } else {
      at.end = Branch(inside, check.edge(), next);
    }
    final prior = check.add(LoadWord(reference, .byte, _color));
    check.end = Branch(check.add(EqualI64(prior, color)), next, marked.edge());
    if (!moves) {
      marked.add(StoreWord(reference, markedHeader, .word32, _armed));
      return (marked, reference);
    }
    final place = marked.advance(bottom, marked.shiftedRight(index, 12), 4);
    final pins = marked.add(LoadWord(place, .word32, _nookPlace));
    if (!young) {
      final more = marked.sum(pins, marked.smaller(pins, marked.number(1)));
      marked.add(StoreWord(place, more, .word32, _nookPlace));
      marked.add(StoreWord(reference, markedHeader, .half, _armed));
      return (marked, reference);
    }
    final move = f.block(), settled = f.block(1);
    marked.end = Branch(pins, move.edge(), settled.edge([reference]));
    final now = move.call(_move, [address, reference]);
    move.end = Branch(now, settled.edge([now]), next);
    final result = settled.parameters.single;
    settled.add(StoreWord(result, markedHeader, .half, _armed));
    return (settled, result);
  }

  /// Leaves an object that a root names on the work stack.
  void _visit(WordBlock at, ValueId address, Edge next, {bool young = false}) {
    final (push, reference) = _mark(at, address, next, young: young);
    _push(push.add, heap, reference);
    push.end = Jump(next);
  }
}
