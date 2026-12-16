part of '../dartc_runtime.dart';

/// Marks what is live without moving it. The first call maps the heap.
///
/// Marks stay set after a collection, so marked objects are old. A young
/// collection marks what the stack's safepoints and the remembered objects
/// name, then what newly marked objects name, and never enters an old
/// object: the barrier remembers an old object a reference was stored into.
/// A full collection, due once what is marked has doubled since the last
/// one, flips the color. Marking an object marks its lines too, and
/// allocation takes only lines without marked objects.
///
/// The allocation budget follows growth in the live set. Only references
/// into the current isolate's arena are candidates for marking.
final class _Collector(
  final PageServices pages,
  final String anchor,
  final _Features features,
) {
  bool get everyAllocation => features.plan.everyAllocation;
  HeapRoots get roots => features.plan.roots;
  final FrameUses frames = features.plan.frames ?? FrameUses.all();

  final f = WordBuilder(collectGarbage);
  late final ValueId heap, start, end, bottom;
  late final ValueId lines, layouts, low;
  late final ValueId far, color, markedHeader;

  bool get reuse => features.plan.indexed;

  LirFunction build() {
    final entry = f.block();
    final arena = _Arena(f, entry, pages, features.mapped);
    if (features.plan._rootless) {
      final (ready, _) = arena.reissue(entry.number(0));
      ready.end = Return(ready.number(0));
      return f.finish();
    }
    heap = arena.heap;
    start = arena.start;
    _open(arena.opened, arena.address);
    final young = arena.prior;
    end = young.add(LoadWord(heap, .word, _end));
    final full = f.block(), walk = f.block();
    low = young.wordIndex(start, end);
    if (reuse) {
      far = young.wordIndex(start, young.add(LoadWord(heap, .word, _back)));
    }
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
    final upper = reuse ? _clearUpper(walk) : walk;
    _clear(full, lowStart, bottom, upper);
    full.add(StoreWord(heap, full.number(0), .word, _old));
    // Marking everything from the roots needs no remembered objects.
    full.add(StoreWord(heap, bottom, .word, _workTop));

    color = walk.add(LoadWord(heap, .word, _epoch));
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

  /// Clear only the part reached by the upper allocation frontier.
  WordBlock _clearUpper(WordBlock walk) {
    final upper = f.block(), clear = f.block();
    upper.end = Branch(
      upper.add(SignedLessI64(far, upper.number(_reserve ~/ 8))),
      clear.edge(),
      walk.edge(),
    );
    final bytes = clear.add(UnsignedDivideI64(far, clear.number(_granule)));
    _clear(
      clear,
      clear.offset(bottom, -_reserve ~/ (8 * _granule)),
      clear.add(SubI64(bottom, bytes)),
      walk,
    );
    return upper;
  }

  void _open(WordBlock mapped, ValueId block) {
    final last = mapped.offset(block, _chunk);
    mapped.grant(heap, block);
    // Collecting before every allocation keeps the limit at the cursor.
    mapped.add(StoreWord(heap, everyAllocation ? block : last, .word, _limit));
    mapped.add(StoreWord(heap, last, .word, _end));
    mapped.add(StoreWord(heap, mapped.number(1), .word, _epoch));
    if (reuse) {
      final back = mapped.offset(block, _reserve);
      mapped.add(StoreWord(heap, back, .word, _back));
      mapped.add(StoreWord(heap, back, .word, _bscan));
      mapped.add(StoreWord(heap, last, .word, _scan));
      mapped.add(StoreWord(heap, last, .word, _edge));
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

  /// An unchanged live set earns one full trace interval at a time.
  /// Bound the variable-size reserve to two such intervals, between
  /// eight chunks and 1/1024 of the arena. At the upper bend the initial
  /// chunk funds one extra byte per live word after two intervals.
  ValueId _allowance(WordBlock b, ValueId marked, ValueId before) {
    final old = b.add(LoadWord(heap, .word, _budget));
    if (!reuse) {
      return b.larger(old, b.scaled(b.add(SubI64(marked, before)), 8));
    }
    final growth = b.add(AddI64(old, b.scaled(marked, 8)));
    final margin = b.add(UnsignedDivideI64(marked, b.number(8)));
    final room = b.larger(
      b.number(_minimumWindow),
      b.smaller(b.scaled(marked, 16), b.number(_reserve ~/ 1024)),
    );
    return b.smaller(b.add(AddI64(margin, room)), growth);
  }

  void _resize(WordBlock drained, ValueId before, ValueId? youngOnly) {
    final due = f.block(), budgeted = f.block(), sized = f.block();
    final marked = drained.add(LoadWord(heap, .word, _old));
    drained.end = youngOnly == null
        ? Jump(due.edge())
        : Branch(youngOnly, budgeted.edge(), due.edge());
    final live = features.native
        ? due.add(AddI64(marked, due.add(LoadWord(heap, .word, _external))))
        : marked;
    due.add(StoreWord(heap, due.add(AddI64(live, live)), .word, _threshold));
    due.end = Jump(budgeted.edge());

    final budget = _allowance(budgeted, marked, before);
    budgeted.add(StoreWord(heap, budget, .word, _budget));
    budgeted.end = Jump(sized.edge());
    final back = reuse
        ? sized.add(LoadWord(heap, .word, _back))
        : sized.offset(start, _reserve);
    final other = sized.distance(back, sized.offset(start, _reserve));
    final wanted = sized.chunks(sized.add(AddI64(marked, budget)));
    final needed = reuse ? sized.add(SubI64(wanted, other)) : wanted;
    final current = sized.distance(start, end);
    final larger = sized.larger(current, needed);
    final reserve = reuse
        ? sized.distance(start, back)
        : sized.number(_reserve);
    final bytes = sized.smaller(reserve, larger);
    final finish = reuse ? f.block() : sized;
    if (reuse) {
      _clear(
        sized,
        sized.offset(heap, _leases),
        sized.offset(heap, heapStateBytes),
        finish,
      );
    }
    final stop = finish.add(AddI64(start, bytes));
    finish.add(StoreWord(heap, stop, .word, _end));
    if (reuse) {
      finish.add(StoreWord(heap, finish.number(0), .word, _top));
      finish.add(StoreWord(heap, finish.number(0), .word, _spent));
      finish.add(StoreWord(heap, back, .word, _bscan));
      finish.add(StoreWord(heap, start, .word, _scan));
      finish.add(StoreWord(heap, stop, .word, _edge));
      finish.add(StoreWord(heap, start, .word, _ahead));
      finish.add(CallDirect(_reuse, [finish.number(0)]));
    }
    if (!reuse) {
      final cursor = finish.add(CallDirect(_nextHole, [start]));
      if (everyAllocation) {
        finish.add(StoreWord(heap, cursor, .word, _limit));
      }
    }
    finish.end = Return(youngOnly ?? finish.number(0));
  }

  /// Zeroes the words from [from] to [to], ending [at], then goes to [next].
  void _clear(WordBlock at, ValueId from, ValueId to, WordBlock next) {
    if (reuse) {
      at.add(
        CallDirect(
          (library: 'libc', name: 'memset'),
          [from, at.number(0), at.distance(from, to)],
        ),
      );
      at.end = Jump(next.edge());
      return;
    }
    // Both regions consist of a positive whole number of words.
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
    final drain = f.block(), pop = f.block(), scan = f.block(1);
    final plain = f.block();
    final remembered = f.block();
    final fields = features.arity == 0 ? drain : f.block();
    final top = drain.add(LoadWord(heap, .word, _workTop));
    final finish = features.weak ? _resolve(drain, done) : done;
    drain.end = Branch(
      drain.add(SubI64(top, bottom)),
      pop.edge(),
      finish.edge(),
    );
    final popped = pop.offset(top, -8);
    pop.add(StoreWord(heap, popped, .word, _workTop));
    pop.end = Jump(scan.edge([pop.add(LoadWord(popped, .word))]));
    final object = scan.parameters.single;
    final layout = features.constantPlan ? null : _descriptor(scan, object);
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

    final weak = features.weak ? _observe(object, extra!, fields) : fields;
    final begin = stride == null ? weak : _elements(object, stride, weak);
    remembered.end = Jump(begin.edge());
    _cover(plain, object, layout, stride, begin);
    if (features.arity == 0) return drain;
    final suffix = features.suffix && features.width != null;
    if (features.arity == 1) {
      final address = suffix
          ? fields.offset(object, features.width! - 8)
          : fields.add(
              AddI64(object, fields.add(LoadWord(layout!, .word32, 8))),
            );
      _visit(fields, address, drain.edge(), scan: scan);
      return drain;
    }
    final field = f.block(1), each = f.block();
    final limit = suffix ? count : extra ?? fields.details(layout!, count);
    final first = suffix ? fields.number(0) : fields.offset(layout!, 8);
    fields.end = Jump(field.edge([first]));
    final p = field.parameters.single;
    field.end = Branch(
      field.add(SignedLessI64(p, limit)),
      each.edge(),
      drain.edge(),
    );
    final address = suffix
        ? each.add(
            SubI64(each.offset(object, features.width! - 8), each.scaled(p, 8)),
          )
        : each.add(AddI64(object, each.add(LoadWord(p, .word32))));
    final following = each.offset(p, suffix ? 1 : 4);
    _visit(
      each,
      address,
      field.edge([following]),
      last: (following, limit),
      scan: scan,
    );
    return drain;
  }

  ValueId _descriptor(WordBlock scan, ValueId object) {
    final tag = scan.add(LoadWord(object, heapFormat.tagWidth));
    return scan.add(AddI64(layouts, _word32(scan, layouts, tag)));
  }

  void _cover(
    WordBlock plain,
    ValueId object,
    ValueId? layout,
    ValueId? stride,
    WordBlock begin,
  ) {
    final bytes = stride != null
        ? plain.extent(layout!, object, stride)
        : features.width != null
        ? plain.number(features.width!)
        : plain.add(LoadWord(layout!, .word32));
    final used = plain.add(LoadWord(heap, .word, _old));
    plain.add(StoreWord(heap, plain.add(AddI64(used, bytes)), .word, _old));
    final lastByte = features.width != null
        ? plain.offset(object, features.width! - 1)
        : plain.offset(plain.add(AddI64(object, bytes)), -1);
    if (features.compact) {
      for (final address in [object, lastByte]) {
        final group = plain.add(
          UnsignedDivideI64(
            plain.distance(start, address),
            plain.number(_granule * 8),
          ),
        );
        final p = plain.add(SubI64(lines, group));
        plain.add(StoreWord(p, plain.number(-1), .byte, 7));
      }
      plain.end = Jump(begin.edge());
      return;
    }
    final first = plain.lineIndex(start, object);
    final last = plain.lineIndex(start, lastByte);
    final byte = plain.scaled(
      plain.add(UnsignedDivideI64(last, plain.number(64))),
      8,
    );
    final address = plain.add(SubI64(lines, byte));
    final lastBit = plain.offset(plain.scaled(byte, 8), 63);
    final lower = plain.add(SubI64(lastBit, last));
    final upper = plain.offset(plain.add(SubI64(lastBit, first)), 1);
    final mask = plain.add(ShiftLeftI64(plain.number(-1), lower));
    final cover = f.block(3),
        partial = f.block(),
        fill = f.block(),
        next = f.block();
    plain.end = Jump(cover.edge([address, mask, upper]));
    final [ptr, bottom, count] = cover.parameters;
    final old = cover.add(LoadWord(ptr, .word));
    cover.end = Branch(
      cover.add(SignedLessI64(count, cover.number(64))),
      partial.edge(),
      fill.edge(),
    );
    final above = partial.add(ShiftLeftI64(partial.number(-1), count));
    final span = partial.add(SubI64(bottom, above));
    partial.add(StoreWord(ptr, partial.add(OrI64(old, span)), .word));
    partial.end = Jump(begin.edge());
    fill.add(StoreWord(ptr, fill.add(OrI64(old, bottom)), .word));
    final rest = fill.offset(count, -64);
    fill.end = Branch(rest, next.edge(), begin.edge());
    next.end = Jump(cover.edge([next.offset(ptr, 8), next.number(-1), rest]));
  }

  WordBlock _elements(ValueId object, ValueId stride, WordBlock done) {
    final test = f.block(),
        array = f.block(),
        item = f.block(1),
        read = f.block();
    test.end = Branch(
      test.add(EqualI64(stride, test.number(8))),
      array.edge(),
      done.edge(),
    );
    final count = array.add(LoadWord(object, .word, heapFormat.count));
    final first = array.offset(object, heapFormat.payload);
    final end = array.advance(first, count, 8);
    array.end = Jump(item.edge([first]));
    final p = item.parameters.single;
    item.end = Branch(
      item.add(SignedLessI64(p, end)),
      read.edge(),
      done.edge(),
    );
    _visit(read, p, item.edge([read.offset(p, 8)]));
    return test;
  }

  /// Marks an unmarked object in the heap the first time and pushes it on
  /// the work stack.
  void _visit(
    WordBlock at,
    ValueId address,
    Edge next, {
    (ValueId, ValueId)? last,
    WordBlock? scan,
  }) {
    final check = f.block(), push = f.block();
    final reference = at.add(LoadWord(address, .word));
    final index = at.wordIndex(start, reference);
    final inside = reuse
        ? at.inParts(index, low, far, at.number(_reserve ~/ 8))
        : at.add(UnsignedLessI64(index, low));
    at.end = Branch(inside, check.edge(), next);
    final prior = check.add(LoadWord(reference, .byte, _color));
    check.end = Branch(check.add(EqualI64(prior, color)), next, push.edge());
    push.add(StoreWord(reference, markedHeader, .word32, _armed));
    // The last edge needs no pending work. Continue directly at the
    // child without pushing it and immediately popping it again.
    if (scan != null && last == null) {
      push.end = Jump(scan.edge([reference]));
      return;
    }
    final enqueue = last == null ? push : f.block();
    if (last != null) {
      final done = push.add(EqualI64(last.$1, last.$2));
      push.end = Branch(done, scan!.edge([reference]), enqueue.edge());
    }
    _push(enqueue.add, heap, reference);
    enqueue.end = Jump(next);
  }
}

/// Both the first collection and later ones operate on one reservation.
/// A program without live roots can take its entire grant on the miss
/// edge itself. No call or frame walk is needed to reclaim the old grant.
final class _Arena(
  final WordBuilder f,
  WordBlock entry,
  PageServices pages,
  int mapped,
) {
  final first = f.block(),
      failed = f.block(),
      opened = f.block(),
      prior = f.block();
  late final ValueId heap, start, address;

  this {
    heap = entry.add(DataAddress(heapState));
    start = entry.add(LoadWord(heap, .word, _start));
    entry.end = Branch(start, prior.edge(), first.edge());
    address = _openArena(first, pages, first.number(mapped), failed, opened);
    opened.add(StoreWord(heap, address, .word, _start));
  }

  (WordBlock, ValueId) base() {
    final ready = f.block(1);
    opened.end = Jump(ready.edge([address]));
    prior.end = Jump(ready.edge([start]));
    return (ready, ready.parameters.single);
  }

  /// Only the bounds and grant number can outlive this operation.
  (WordBlock, ValueId) reissue(ValueId bytes) {
    opened.add(StoreWord(heap, opened.offset(address, _chunk), .word, _limit));
    final (ready, base) = this.base();
    final claim = f.block();
    ready.end = Branch(
      ready.add(SignedLessI64(ready.number(_reserve), bytes)),
      failed.edge(),
      claim.edge(),
    );
    final after = claim.add(AddI64(base, bytes));
    final high = claim.larger(after, claim.add(LoadWord(heap, .word, _limit)));
    claim.add(StoreWord(heap, high, .word, _limit));
    claim.grant(heap, base, cursor: after);
    return (claim, base);
  }
}

ValueId _openArena(
  WordBlock first,
  PageServices pages,
  ValueId bytes,
  WordBlock failed,
  WordBlock opened,
) {
  final address = _mapPages(first, pages, bytes);
  first.end = Branch(
    first.add(EqualI64(address, first.number(-1))),
    failed.edge(),
    opened.edge(),
  );
  _abort(failed, pages);
  return address;
}
