part of '../dartc_runtime.dart';

/// Marks what is live without moving it. The first call maps the heap.
///
/// Marks stay set after a collection, so marked objects are old. A young
/// collection marks what the stack's safepoints and the remembered objects
/// name, then what newly marked objects name, and never enters an old
/// object: the barrier remembers an old object a reference was stored into.
/// A full collection, due once what is marked has doubled since the last
/// one, first clears every mark. Marking an object marks its lines too, and
/// allocation takes only lines without marked objects.
///
/// The allocation budget follows growth in the live set. Only references
/// into the current isolate's arena are candidates for marking.
final class _Collector(
  final PageServices pages,
  final String anchor,
  final bool everyAllocation,
  final HeapRoots roots,
  final _Features features,
  final FrameUses frames,
) {
  final f = WordBuilder(collectGarbage);
  late final ValueId heap, start, end, marks, bottom;
  late final ValueId lines, layouts;

  bool get reuse => features.inline && !everyAllocation;

  LirFunction build() {
    final entry = f.block(), first = f.block(), failed = f.block();
    final mapped = f.block(), young = f.block(), full = f.block();
    final walk = f.block();
    heap = entry.add(DataAddress(heapState));
    start = entry.add(LoadWord(heap, .word, _start));
    entry.end = Branch(start, young.edge(), first.edge());

    final block = _mapPages(first, pages, first.number(_mapped));
    first.end = Branch(
      first.add(EqualI64(block, first.number(-1))),
      failed.edge(),
      mapped.edge(),
    );
    _abort(failed, pages);
    _open(mapped, block);

    end = young.add(LoadWord(heap, .word, _end));
    marks = young.offset(start, _marks);
    bottom = young.offset(marks, _work - _marks);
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
    young.add(StoreWord(heap, young.number(0), .word, _traced));
    young.end = youngOnly == null
        ? Jump(full.edge())
        : Branch(youngOnly, walk.edge(), full.edge());

    final capacity = full.distance(start, end);
    final lineCount = full.add(
      UnsignedDivideI64(capacity, full.number(_lineBytes)),
    );
    final granules = full.add(
      UnsignedDivideI64(capacity, full.number(_granule)),
    );
    _clear(
      full,
      full.add(SubI64(marks, lineCount)),
      full.add(AddI64(marks, granules)),
      walk,
    );
    full.add(StoreWord(heap, full.number(0), .word, _old));
    // Marking everything from the roots needs no remembered objects.
    full.add(StoreWord(heap, bottom, .word, _workTop));

    if (features.weak) {
      walk.add(
        StoreWord(heap, walk.offset(start, _pendingArea), .word, _weakTop),
      );
    }
    late final setup = f.block();
    _walk(walk, () => _globals(_rootVectors(setup)));
    final drained = f.block();
    lines = setup.offset(marks, -1);
    layouts = setup.add(DataAddress(heapLayouts));
    setup.end = Jump(_drain(drained).edge());
    if (features.native) {
      drained.add(CallDirect(_releaseNative, [drained.number(0)]));
    }

    _resize(drained, old, youngOnly);
    return f.finish();
  }

  void _open(WordBlock mapped, ValueId block) {
    mapped.add(StoreWord(heap, block, .word, _start));
    final last = mapped.offset(block, _chunk);
    mapped.add(StoreWord(heap, block, .word, _cursor));
    // Collecting before every allocation keeps the limit at the cursor.
    mapped.add(StoreWord(heap, everyAllocation ? block : last, .word, _limit));
    mapped.add(StoreWord(heap, last, .word, _end));
    if (reuse) {
      mapped.add(StoreWord(heap, last, .word, _scan));
      mapped.add(StoreWord(heap, mapped.number(_chunk), .word, _spent));
    }
    mapped.add(StoreWord(heap, mapped.offset(block, _work), .word, _workTop));
    final chunk = mapped.number(_chunk);
    mapped.add(StoreWord(heap, chunk, .word, _budget));
    // A region can start before the arena exists. Its first allocation
    // changes the epoch just as a collection does.
    mapped.add(StoreWord(heap, mapped.number(1), .word, _epoch));
    mapped.add(StoreWord(heap, block, .word, _fresh));
    mapped.add(
      StoreWord(heap, everyAllocation ? block : last, .word, _fresh + 8),
    );
    mapped.end = Return(mapped.number(0));
  }

  /// Track the growth of the live set. Variable-size requests can leave
  /// a fragmented arena, so limit their headroom relative to the live set.
  ValueId _allowance(WordBlock b, ValueId marked, ValueId before) {
    final added = b.add(SubI64(marked, before));
    final wanted = b.scaled(added, reuse ? 16 : 8);
    final old = b.add(LoadWord(heap, .word, _budget));
    final goal = b.add(
      SelectI64(b.add(SignedLessI64(old, wanted)), wanted, old),
    );
    if (!reuse) return goal;
    final quarter = b.add(UnsignedDivideI64(marked, b.number(4)));
    return _atMost(b, goal, b.offset(quarter, 8 * _chunk));
  }

  void _resize(WordBlock drained, ValueId before, ValueId? youngOnly) {
    final due = f.block(), budgeted = f.block(), sized = f.block();
    final marked = drained.add(
      AddI64(
        drained.add(LoadWord(heap, .word, _old)),
        drained.add(LoadWord(heap, .word, _traced)),
      ),
    );
    drained.add(StoreWord(heap, marked, .word, _old));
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
    final needed = sized.chunks(sized.add(AddI64(marked, budget)));
    final current = sized.distance(start, end);
    final larger = sized.add(
      SelectI64(sized.add(SignedLessI64(current, needed)), needed, current),
    );
    final reserve = sized.number(_reserve);
    final bytes = sized.add(
      SelectI64(sized.add(SignedLessI64(reserve, larger)), reserve, larger),
    );
    final finish = reuse ? f.block() : sized;
    if (reuse) {
      _clear(
        sized,
        sized.offset(heap, _free),
        sized.offset(heap, heapStateBytes),
        finish,
      );
    }
    final stop = finish.add(AddI64(start, bytes));
    finish.add(StoreWord(heap, stop, .word, _end));
    final cursor = finish.add(CallDirect(_nextHole, [start]));
    if (reuse) {
      finish.add(StoreWord(heap, finish.number(0), .word, _top));
      final limit = finish.add(LoadWord(heap, .word, _limit));
      finish.add(
        StoreWord(heap, finish.distance(cursor, limit), .word, _spent),
      );
      finish.add(StoreWord(heap, limit, .word, _scan));
    }
    if (everyAllocation) {
      finish.add(StoreWord(heap, cursor, .word, _limit));
    }
    for (final word in [0, 8]) {
      final left = word == 0 || everyAllocation
          ? cursor
          : finish.add(LoadWord(heap, .word, _limit));
      finish.add(StoreWord(heap, left, .word, _fresh + word));
    }
    final epoch = finish.add(LoadWord(heap, .word, _epoch));
    finish.add(StoreWord(heap, finish.offset(epoch, 1), .word, _epoch));
    finish.end = Return(finish.number(0));
  }

  ValueId _atMost(WordBlock b, ValueId a, ValueId limit) =>
      b.add(SelectI64(b.add(SignedLessI64(limit, a)), limit, a));

  /// The byte that tells whether a marked object lies in the line of
  /// [address].
  ValueId _lineMark(WordBlock block, ValueId address) =>
      block.add(SubI64(lines, _line(block, start, address)));

  /// Zeroes the words from [from] to [to], ending [at], then goes to [next].
  void _clear(WordBlock at, ValueId from, ValueId to, WordBlock next) {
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
    final fields = f.block(), field = f.block(1), each = f.block();
    final top = drain.add(LoadWord(heap, .word, _workTop));
    final finish = features.weak ? _settle(drain, done) : done;
    drain.end = Branch(
      drain.add(SubI64(top, bottom)),
      pop.edge(),
      finish.edge(),
    );
    final popped = pop.offset(top, -8);
    pop.add(StoreWord(heap, popped, .word, _workTop));
    pop.end = Jump(scan.edge([pop.add(LoadWord(popped, .word))]));
    final object = scan.parameters.single;
    final tag = scan.add(LoadWord(object, heapFormat.tagWidth));
    final layout = scan.add(AddI64(layouts, _word32(scan, layouts, tag)));
    final count = scan.add(LoadWord(layout, .word32, 4));
    final extra = features.inline || features.weak
        ? scan.details(layout, count)
        : null;
    final stride = features.inline ? scan.add(LoadWord(extra!, .word32)) : null;
    final mark = _markOf(scan, object);
    scan.end = Branch(
      scan.add(EqualI64(scan.add(LoadWord(mark, .byte)), scan.number(1))),
      plain.edge(),
      remembered.edge(),
    );
    remembered.add(StoreWord(mark, remembered.number(1), .byte));

    final weak = features.weak ? _defer(object, extra!, fields) : fields;
    final begin = stride == null ? weak : _elements(object, stride, weak);
    remembered.end = Jump(begin.edge());
    _cover(plain, object, layout, stride, begin);
    fields.end = Jump(field.edge([fields.number(0)]));
    final n = field.parameters.single;
    field.end = Branch(
      field.add(SignedLessI64(n, count)),
      each.edge(),
      drain.edge(),
    );
    final address = features.suffix && features.width != null
        ? each.add(
            SubI64(each.offset(object, features.width! - 8), each.scaled(n, 8)),
          )
        : each.add(AddI64(object, _word32(each, each.offset(layout, 8), n)));
    final following = each.offset(n, 1);
    _visit(
      each,
      address,
      field.edge([following]),
      last: each.add(EqualI64(following, count)),
      scan: scan,
    );
    return drain;
  }

  void _cover(
    WordBlock plain,
    ValueId object,
    ValueId layout,
    ValueId? stride,
    WordBlock begin,
  ) {
    final bytes = stride != null
        ? plain.extent(layout, object, stride)
        : features.width != null
        ? plain.number(features.width!)
        : plain.add(LoadWord(layout, .word32));
    final lastByte = features.width != null
        ? plain.offset(object, features.width! - 1)
        : plain.offset(plain.add(AddI64(object, bytes)), -1);
    final last = _lineMark(plain, lastByte);
    final first = _lineMark(plain, object);
    final used = plain.add(LoadWord(heap, .word, _traced));
    plain.add(StoreWord(heap, plain.add(AddI64(used, bytes)), .word, _traced));
    plain.add(StoreWord(first, plain.number(-1), .byte));
    plain.add(StoreWord(last, plain.number(-1), .byte));
    if (features.compact) {
      plain.end = Jump(begin.edge());
      return;
    }
    final marking = f.block(1), line = f.block();
    plain.end = Jump(marking.edge([plain.offset(last, 1)]));
    final mark = marking.parameters.single;
    marking.end = Branch(
      marking.add(SignedLessI64(mark, first)),
      line.edge(),
      begin.edge(),
    );
    line.add(StoreWord(mark, line.number(-1), .byte));
    line.end = Jump(marking.edge([line.offset(mark, 1)]));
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

  /// The mark byte of [object]: zero when it is unmarked, and
  /// [_remembered] when it is old and remembered.
  ValueId _markOf(WordBlock block, ValueId object) => block.add(
    AddI64(
      marks,
      block.add(
        UnsignedDivideI64(
          block.add(SubI64(object, start)),
          block.number(_granule),
        ),
      ),
    ),
  );

  /// Marks an unmarked object in the heap the first time and pushes it on
  /// the work stack.
  void _visit(
    WordBlock at,
    ValueId address,
    Edge next, {
    ValueId? last,
    WordBlock? scan,
  }) {
    final inside = f.block(), check = f.block(), push = f.block();
    final reference = at.add(LoadWord(address, .word));
    at.end = Branch(
      at.add(SignedLessI64(reference, start)),
      next,
      inside.edge(),
    );
    inside.end = Branch(
      inside.add(SignedLessI64(reference, end)),
      check.edge(),
      next,
    );
    final aligned = roots.untyped ? f.block() : check;
    if (aligned != check) {
      check.end = Branch(check.remainder(reference), next, aligned.edge());
    }
    final mark = _markOf(aligned, reference);
    aligned.end = Branch(aligned.add(LoadWord(mark, .byte)), next, push.edge());
    push.add(StoreWord(mark, push.number(1), .byte));
    // The last edge needs no pending work. Continue directly at the
    // child without pushing it and immediately popping it again.
    final enqueue = last == null ? push : f.block();
    if (last != null) {
      push.end = Branch(last, scan!.edge([reference]), enqueue.edge());
    }
    _push(enqueue.add, heap, reference);
    enqueue.end = Jump(next);
  }
}
