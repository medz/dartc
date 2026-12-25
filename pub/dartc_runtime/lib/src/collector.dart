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
  final PageServices pages,
  final String anchor,
  final _Features features,
) {
  bool get everyAllocation => features.plan.everyAllocation;
  HeapRoots get roots => features.plan.roots;
  final FrameUses frames = features.plan.frames ?? FrameUses.all();

  final f = WordBuilder(_collectGarbage);
  late final ValueId heap, start, end, bottom;
  late final ValueId lines, layouts, low;
  late final ValueId color, markedHeader;
  late final WordBlock again;

  bool get reuse => features.plan.indexed;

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
    heap = arena.heap;
    start = arena.start;
    _open(arena.opened, arena.address);
    final young = again = arena.prior;
    end = young.add(LoadWord(heap, .word, _end));
    final full = f.block(), walk = f.block();
    low = young.wordIndex(start, end);
    bottom = young.offset(start, _work);
    final old = young.add(LoadWord(heap, .word, _old));
    var threshold = young.add(LoadWord(heap, .word, _threshold));
    // Bound retained garbage even when the old generation stops growing.
    if (reuse) {
      final spent = young.add(LoadWord(heap, .word, _spent));
      final charge = young.add(UnsignedDivideI64(spent, young.number(8)));
      threshold = young.add(SubI64(threshold, charge));
      young.add(StoreWord(heap, threshold, .word, _threshold));
    }
    final live = features.native
        ? young.add(AddI64(old, young.add(LoadWord(heap, .word, _external))))
        : old;
    final youngOnly = everyAllocation
        ? null
        : young.add(SignedLessI64(live, threshold));
    young.end = youngOnly == null
        ? Jump(full.edge())
        : Branch(youngOnly, walk.edge(), full.edge());

    // A bitmap byte covers eight granules, or _granule words.
    final size = full.add(UnsignedDivideI64(low, full.number(_granule)));
    final lowStart = full.add(SubI64(bottom, size));
    // Surviving headers carry the preceding color. Fresh headers
    // have neither color, including when an old address was reused.
    final prior = full.add(LoadWord(heap, .word, _epoch));
    full.add(
      StoreWord(heap, full.add(SubI64(full.number(3), prior)), .word, _epoch),
    );
    _clear(full, lowStart, size, walk);
    full.add(StoreWord(heap, full.number(0), .word, _old));
    if (reuse) full.add(StoreWord(heap, full.number(0), .word, _untraced));
    // Marking everything from the roots needs no remembered objects.
    full.add(StoreWord(heap, bottom, .word, _workTop));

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
    setup.end = Jump(_drain(drained).edge());
    _resize(drained, old, youngOnly);
    return f.finish();
  }

  void _open(WordBlock mapped, ValueId block) {
    final last = mapped.offset(block, _chunk);
    if (pages.commit case final commit?) {
      if (reuse) {
        mapped.call(commit, [
          mapped.offset(block, _reserve),
          mapped.number(_indexBytes),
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

  /// What the program may allocate until the next collection. It pays for
  /// what every collection reads again: the stack, the remembered objects
  /// and the marks among which the allocator looks for space.
  ///
  /// Each byte of room costs memory, and tracing costs time once per room.
  /// The sum is least where the room grows with the root of what is traced.
  /// The numbers and text in an array are not.
  ValueId _allowance(WordBlock b, ValueId marked) {
    final read = b.add(LoadWord(heap, .word, _scanned));
    final marks = b.add(UnsignedDivideI64(marked, b.number(_granule)));
    final repeated = b.offset(b.add(AddI64(read, marks)), _minimumWindow);
    final traced = reuse
        ? b.add(SubI64(marked, b.add(LoadWord(heap, .word, _untraced))))
        : marked;
    final root = b.add(
      F64ToSignedI64(b.add(SqrtF64(b.add(SignedI64ToF64(traced))))),
    );
    return b.larger(repeated, b.scaled(root, _rootScale));
  }

  void _resize(WordBlock drained, ValueId before, ValueId? youngOnly) {
    final due = f.block();
    var sized = f.block();
    final marked = drained.add(LoadWord(heap, .word, _old));
    final live = features.native
        ? drained.add(
            AddI64(marked, drained.add(LoadWord(heap, .word, _external))),
          )
        : marked;
    final budget = _allowance(drained, marked);
    final wanted = drained.smaller(
      drained.number(_reserve),
      drained.chunks(drained.add(AddI64(marked, budget))),
    );
    final current = drained.distance(start, end);
    if (youngOnly == null) {
      drained.end = Jump(due.edge());
    } else {
      // Garbage never makes the arena grow. What young collections kept may
      // have died since, so trace all of it before asking for more.
      final kept = f.block(), trace = f.block();
      drained.end = Branch(youngOnly, kept.edge(), due.edge());
      final threshold = kept.add(LoadWord(heap, .word, _threshold));
      kept.end = Branch(
        kept.add(
          SelectI64(
            kept.add(SignedLessI64(live, threshold)),
            kept.number(0),
            kept.add(SignedLessI64(current, wanted)),
          ),
        ),
        trace.edge(),
        sized.edge(),
      );
      trace.add(StoreWord(heap, trace.number(0), .word, _threshold));
      trace.end = Jump(again.edge());
    }
    final room = _spare(due, live, before, marked, budget);
    due.add(StoreWord(heap, due.add(AddI64(live, room)), .word, _threshold));
    due.end = Jump(sized.edge());

    sized.add(StoreWord(heap, budget, .word, _budget));
    if (features.native) {
      final external = sized.add(LoadWord(heap, .word, _external));
      final more = sized.larger(sized.shiftedRight(external, 1), budget);
      final limit = sized.add(AddI64(external, more));
      sized.add(StoreWord(heap, limit, .word, _externalLimit));
    }
    ValueId? given;
    var bytes = sized.larger(current, wanted);
    if (reuse) {
      (sized, bytes, given) = _share(sized, wanted, current, youngOnly!);
    }
    final finish = reuse ? f.block() : sized;
    if (reuse) {
      _clear(
        sized,
        sized.offset(start, _reserve),
        sized.number(_indexBytes),
        finish,
      );
    }
    final stop = finish.add(AddI64(start, bytes));
    if (pages.commit != null) finish.call(_extendHeap, [start, end, stop]);
    finish.add(StoreWord(heap, stop, .word, _end));
    if (reuse) {
      finish.adds(heap, end);
      finish.add(StoreWord(heap, finish.number(0), .word, _top));
      finish.add(StoreWord(heap, finish.number(0), .word, _spent));
      finish.add(StoreWord(heap, start, .word, _scan));
      finish.call(_gatherSpans, [given!]);
    } else {
      final cursor = finish.add(CallDirect(_nextHole, [start]));
      if (everyAllocation) {
        finish.add(StoreWord(heap, cursor, .word, _limit));
      }
    }
    finish.end = Return(youngOnly ?? finish.number(0));
  }

  /// How large the arena is from now on, and one if the program no longer uses
  /// as much of it, so that the rest can go back to the system.
  ///
  /// A former peak is given up once the program went without it for as long as
  /// it had run before, or while it was granted that peak many times. So even one
  /// that always returns to its peak pays little for new pages. One that still
  /// needs a good part of the peak waits several times as long: with less room
  /// it would trace what lives more often, and it gets back less.
  (WordBlock, ValueId, ValueId) _share(
    WordBlock b,
    ValueId wanted,
    ValueId current,
    ValueId youngOnly,
  ) {
    final needs = f.block(2), full = f.block(), calm = f.block();
    final settled = f.block(), fewer = f.block(), stay = f.block();
    final next = f.block(2);
    final used = b.distance(b.add(LoadWord(heap, .word, _idle)), current);
    final granted = b.add(
      AddI64(
        b.add(LoadWord(heap, .word, _granted)),
        b.add(LoadWord(heap, .word, _spent)),
      ),
    );
    b.add(StoreWord(heap, granted, .word, _granted));
    final largest = b.larger(b.add(LoadWord(heap, .word, _largest)), current);
    b.add(StoreWord(heap, largest, .word, _largest));
    final twice = b.scaled(wanted, 2);
    final more = b.add(
      SelectI64(
        b.add(SignedLessI64(used, wanted)),
        b.larger(wanted, b.smaller(largest, twice)),
        used,
      ),
    );
    b.end = Branch(
      b.add(SignedLessI64(used, twice)),
      needs.edge([more, b.number(0)]),
      full.edge(),
    );
    stay.end = Jump(next.edge([used, stay.number(0)]));
    full.end = Branch(youngOnly, stay.edge(), calm.edge());
    final last = calm.add(LoadWord(heap, .word, _needed));
    final least = calm.smaller(last, calm.scaled(largest, 16));
    final need = calm.add(UnsignedDivideI64(calm.scaled(twice, 16), used));
    final patience = calm.add(MulI64(least, calm.offset(need, 1)));
    calm.end = Branch(
      calm.add(SignedLessI64(calm.distance(last, granted), patience)),
      stay.edge(),
      settled.edge(),
    );
    // To read the marks takes the longer the larger the arena is.
    final few = settled.larger(
      twice,
      settled.start(settled.shiftedRight(current, 3)),
    );
    settled.end = Branch(
      settled.add(SignedLessI64(used, settled.scaled(few, 2))),
      stay.edge(),
      fewer.edge(),
    );
    // The peak may have left many remembered objects on the work stack. It is
    // empty now, and had room for a word for the smallest object.
    _discard(fewer, pages, bottom, fewer.shiftedRight(current, 1));
    fewer.end = Jump(needs.edge([few, fewer.number(1)]));
    needs.add(StoreWord(heap, granted, .word, _needed));
    needs.end = Jump(next.edge(needs.parameters));
    final [share, given] = next.parameters;
    final bytes = next.larger(current, share);
    next.add(StoreWord(heap, next.distance(share, bytes), .word, _idle));
    return (next, bytes, given);
  }

  /// How much young collections may add before the next full one. Where all
  /// that they kept has died since, half as much as lives is the most to keep
  /// again. Where none has, tracing was in vain. Less than one budget cannot
  /// pay for a trace of its own.
  ValueId _spare(
    WordBlock b,
    ValueId live,
    ValueId before,
    ValueId marked,
    ValueId budget,
  ) {
    final died = b.add(SubI64(before, marked));
    final most = b.smaller(live, b.add(SubI64(live, died)));
    return b.larger(b.larger(b.shiftedRight(live, 1), most), budget);
  }

  /// Zeroes [bytes] from [from] on, ending [at], then goes to [next].
  void _clear(WordBlock at, ValueId from, ValueId bytes, WordBlock next) {
    if (reuse) {
      at.add(
        CallDirect(Declaration(library: 'libc', name: 'memset'), [
          from,
          at.number(0),
          bytes,
        ]),
      );
      at.end = Jump(next.edge());
      return;
    }
    final to = at.add(AddI64(from, bytes));
    // The region consists of a positive whole number of words.
    final word = f.block(1);
    at.end = Jump(word.edge([from]));
    final address = word.parameters.single;
    word.add(StoreWord(address, word.number(0), .word));
    final after = word.offset(address, 8);
    word.end = Branch(
      word.add(SignedLessI64(after, to)),
      word.edge([after]),
      next.edge(),
    );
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
    final read = counted.add(LoadWord(heap, .word, _scanned));
    counted.add(
      StoreWord(heap, counted.add(AddI64(read, extent)), .word, _scanned),
    );

    final fields = features.arity == 0 ? drain : f.block(1);
    var rest = fields;
    if (stride != null) rest = _postpone(object, stride, rest);
    final next = features.weak
        ? _observe(object, extra!, rest.edge([top]))
        : rest.edge([top]);
    counted.end = Jump(next);
    _cover(plain, object, layout, stride, next);
    if (features.arity != 0) {
      _references(fields, object, layout, count, extra, drain, scan);
    }
    return begin;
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
      final (child, reference) = _mark(fields, address, drain.edge([top]));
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
    final used = b.add(LoadWord(heap, .word, _old));
    b.add(StoreWord(heap, b.add(AddI64(used, bytes)), .word, _old));
    final first = b.distance(start, object);
    final last = b.offset(b.add(AddI64(first, bytes)), -1);
    // A shift takes the place in the word from the low bits of its count.
    final ones = b.number(-1);
    final head = b.add(
      ShiftRightByI64(ones, b.shiftedRight(first, 3), signed: false),
    );
    final foot = b.add(
      ShiftLeftI64(ones, b.add(SubI64(ones, b.shiftedRight(last, 3)))),
    );
    ValueId place(WordBlock b, ValueId word) =>
        b.add(SubProductI64(lines, word, b.number(8)));
    void mark(WordBlock b, ValueId at, ValueId bits) => b.add(
      StoreWord(at, b.add(OrI64(b.add(LoadWord(at, .word)), bits)), .word),
    );
    final from = b.shiftedRight(first, 9), to = b.shiftedRight(last, 9);
    final one = f.block(), two = f.block(), inner = f.block();
    b.end = Branch(b.add(EqualI64(from, to)), one.edge(), two.edge());
    mark(one, place(one, from), one.add(AndI64(head, foot)));
    one.end = Jump(next);
    final at = place(two, from);
    mark(two, at, head);
    mark(two, place(two, to), foot);
    final between = two.offset(two.distance(from, to), -1);
    two.end = Branch(between, inner.edge(), next);
    // One word stands for all between the ends, however large the object.
    inner.add(StoreWord(at, inner.offset(between, _wideMark), .word, -8));
    inner.end = Jump(next);
  }

  /// The size of an object, in the block that follows.
  (WordBlock, ValueId) _extent(
    WordBlock b,
    ValueId object,
    ValueId? layout,
    ValueId? stride, {
    bool marks = false,
  }) {
    if (features.width case final width?) return (b, b.number(width));
    final fixed = b.add(LoadWord(layout!, .word32));
    if (stride == null) return (b, fixed);
    final array = f.block(), sized = f.block(1);
    b.end = Branch(stride, array.edge(), sized.edge([fixed]));
    final count = array.add(LoadWord(object, .word, heapFormat.count));
    final inline = array.add(MulI64(stride, count));
    if (marks && reuse) {
      final sum = array.add(LoadWord(heap, .word, _untraced));
      final traced = array.add(EqualI64(stride, array.number(8)));
      final more = array.add(SelectI64(traced, array.number(0), inline));
      array.add(
        StoreWord(heap, array.add(AddI64(sum, more)), .word, _untraced),
      );
    }
    array.end = Jump(sized.edge([array.add(AddI64(fixed, inline))]));
    return (sized, sized.parameters.single);
  }

  /// Leaves the elements of an array on the work stack: where they end, and
  /// where the next one is with the lowest bit set.
  WordBlock _postpone(ValueId object, ValueId stride, WordBlock next) {
    final test = f.block(1), array = f.block();
    final top = test.parameters.single;
    test.end = Branch(
      test.add(EqualI64(stride, test.number(8))),
      array.edge(),
      next.edge([top]),
    );
    final count = array.add(LoadWord(object, .word, heapFormat.count));
    final first = array.offset(object, heapFormat.payload);
    array.add(StoreWord(top, array.advance(first, count, 8), .word));
    array.add(StoreWord(top, array.offset(first, 1), .word, 8));
    array.end = Jump(next.edge([array.offset(top, 16)]));
    return test;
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
    final end = resume.add(LoadWord(top, .word));
    resume.end = Jump(item.edge([resume.offset(last, -1)]));
    final p = item.parameters.single;
    item.end = Branch(
      item.add(SignedLessI64(p, end)),
      read.edge(),
      drain.edge([top]),
    );
    final following = read.offset(p, 8);
    final (child, reference) = _mark(read, p, item.edge([following]));
    child.add(StoreWord(popped, child.offset(following, 1), .word));
    child.end = Jump(scan.edge([reference, child.offset(popped, 8)]));
    return resume;
  }

  /// Marks an unmarked object in the heap the first time, which leads to the
  /// block that this gives.
  (WordBlock, ValueId) _mark(WordBlock at, ValueId address, Edge next) {
    final check = f.block(), marked = f.block();
    final reference = at.add(LoadWord(address, .word));
    final index = at.wordIndex(start, reference);
    final inside = at.add(UnsignedLessI64(index, low));
    at.end = Branch(inside, check.edge(), next);
    final prior = check.add(LoadWord(reference, .byte, _color));
    check.end = Branch(check.add(EqualI64(prior, color)), next, marked.edge());
    marked.add(StoreWord(reference, markedHeader, .word32, _armed));
    return (marked, reference);
  }

  /// Leaves an object that a root names on the work stack.
  void _visit(WordBlock at, ValueId address, Edge next) {
    final (push, reference) = _mark(at, address, next);
    _push(push.add, heap, reference);
    push.end = Jump(next);
  }
}
