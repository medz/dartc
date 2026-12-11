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
/// Allocation collects once it has taken a budget of holes, which doubles
/// while it is less than eight times what a collection marked, so marking
/// costs at most an eighth of allocating. A stack word between this frame and the stack base
/// is a frame object, which holds no references.
LirFunction collect(
  PageServices pages, {
  required String anchor,
  required bool everyAllocation,
}) => _Collector(pages, anchor, everyAllocation).build();

final class _Collector(
  final PageServices pages,
  final String anchor,
  final bool everyAllocation,
) {
  final f = WordBuilder(collectGarbage);
  late final ValueId heap, here, base, start, end, marks, bottom;
  late final ValueId lines, layouts;

  LirFunction build() {
    final entry = f.block(), first = f.block(), failed = f.block();
    final mapped = f.block(), young = f.block(), full = f.block();
    final walk = f.block(), drained = f.block();
    heap = entry.add(DataAddress(heapState, pageStart: true));
    here = entry.add(FrameAddress());
    base = entry.add(LoadWord(heap, .word));
    start = entry.add(LoadWord(heap, .word, _start));
    entry.end = Branch(start, young.edge(), first.edge());

    final block = _mapPages(first, pages, first.number(_mapped));
    first.end = Branch(
      first.add(EqualI64(block, first.number(-1))),
      failed.edge(),
      mapped.edge(),
    );
    _abort(failed, pages);
    mapped.add(StoreWord(heap, block, .word, _start));
    final last = mapped.offset(block, _chunk);
    mapped.add(StoreWord(heap, block, .word, _cursor));
    // Collecting before every allocation keeps the limit at the cursor.
    mapped.add(StoreWord(heap, everyAllocation ? block : last, .word, _limit));
    mapped.add(StoreWord(heap, last, .word, _end));
    mapped.add(StoreWord(heap, mapped.offset(block, _work), .word, _workTop));
    mapped.add(StoreWord(heap, mapped.number(_chunk), .word, _budget));
    mapped.end = Return(mapped.number(0));

    end = young.add(LoadWord(heap, .word, _end));
    marks = young.offset(start, _marks);
    bottom = young.offset(start, _work);
    lines = young.offset(start, _marks - 1);
    layouts = young.add(DataAddress(heapLayouts));
    final old = young.add(LoadWord(heap, .word, _old));
    final threshold = young.add(LoadWord(heap, .word, _threshold));
    final youngOnly = everyAllocation
        ? null
        : young.add(SignedLessI64(old, threshold));
    young.add(StoreWord(heap, young.number(0), .word, _traced));
    young.end = youngOnly == null
        ? Jump(full.edge())
        : Branch(youngOnly, walk.edge(), full.edge());

    final capacity = full.add(SubI64(end, start));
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

    walk.end = Jump(_walk(_drain(drained)).edge());

    _resize(drained, old, youngOnly);
    return f.finish();
  }

  /// Counts what this collection marked; after a full collection, the next
  /// one is due once that has doubled. The budget doubles while it is less
  /// than eight times what is marked beyond what was before, which is what
  /// a young collection marked and at most what survived of the young
  /// objects in a full one. The heap grows to hold what is marked plus the
  /// budget, in chunks, within the reserve.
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
    due.add(
      StoreWord(heap, due.add(AddI64(marked, marked)), .word, _threshold),
    );
    due.end = Jump(budgeted.edge());

    final added = budgeted.add(SubI64(marked, before));
    final doubled = _doubled(
      budgeted,
      budgeted.add(LoadWord(heap, .word, _budget)),
      budgeted.add(MulI64(added, budgeted.number(8))),
      sized,
    );
    sized.add(StoreWord(heap, doubled, .word, _budget));
    final budget = doubled;
    final needed = sized.add(
      MulI64(
        sized.add(
          UnsignedDivideI64(
            sized.offset(sized.add(AddI64(marked, budget)), _chunk - 1),
            sized.number(_chunk),
          ),
        ),
        sized.number(_chunk),
      ),
    );
    final current = sized.add(SubI64(end, start));
    final larger = sized.add(
      SelectI64(sized.add(SignedLessI64(current, needed)), needed, current),
    );
    final reserve = sized.number(_reserve);
    final bytes = sized.add(
      SelectI64(sized.add(SignedLessI64(reserve, larger)), reserve, larger),
    );
    final finish = sized;
    finish.add(StoreWord(heap, finish.add(AddI64(start, bytes)), .word, _end));
    finish.add(CallDirect(_nextHole, [start]));
    if (everyAllocation) {
      final cursor = finish.add(LoadWord(heap, .word, _cursor));
      finish.add(StoreWord(heap, cursor, .word, _limit));
    }
    for (final word in [0, 8]) {
      final left = finish.add(LoadWord(heap, .word, _cursor + word));
      finish.add(StoreWord(heap, left, .word, _fresh + word));
    }
    final epoch = finish.add(LoadWord(heap, .word, _epoch));
    finish.add(StoreWord(heap, finish.offset(epoch, 1), .word, _epoch));
    finish.end = Return(finish.number(0));
  }

  /// Doubles [bytes] while it is less than [needed] and within the reserve,
  /// ending [at], and gives the result in [next], which comes after.
  ValueId _doubled(
    WordBlock at,
    ValueId bytes,
    ValueId needed,
    WordBlock next,
  ) {
    final size = f.block(1), grows = f.block(), done = f.block(1);
    at.end = Jump(size.edge([bytes]));
    final current = size.parameters.single;
    size.end = Branch(
      size.add(SignedLessI64(current, needed)),
      grows.edge(),
      done.edge([current]),
    );
    final twice = grows.add(AddI64(current, current));
    grows.end = Branch(
      grows.add(SignedLessI64(grows.number(_reserve), twice)),
      done.edge([current]),
      size.edge([twice]),
    );
    final result = done.parameters.single;
    done.end = Jump(next.edge());
    return result;
  }

  /// The byte that tells whether a marked object lies in the line of
  /// [address].
  ValueId _lineMark(WordBlock block, ValueId address) =>
      block.add(SubI64(lines, _line(block, start, address)));

  /// Zeroes the words from [from] to [to], ending [at], then goes to [next].
  void _clear(WordBlock at, ValueId from, ValueId to, WordBlock next) {
    final loop = f.block(1), word = f.block();
    at.end = Jump(loop.edge([from]));
    final address = loop.parameters.single;
    loop.end = Branch(
      loop.add(SignedLessI64(address, to)),
      word.edge(),
      next.edge(),
    );
    word.add(StoreWord(address, word.number(0), .word));
    word.end = Jump(loop.edge([word.offset(address, 8)]));
  }

  /// Follows the frame records from this frame to the stack base and visits
  /// each slot that the safepoint at a record's return address names. A
  /// binary search finds the safepoint; a return address into runtime code
  /// has none.
  WordBlock _walk(WordBlock done) {
    final entry = f.block(), walk = f.block(1), frame = f.block();
    final search = f.block(2), probe = f.block(), lower = f.block();
    final found = f.block(1), slot = f.block(1), root = f.block();
    final table = entry.add(DataAddress(heapSafepoints));
    final text = entry.add(DataAddress(anchor));
    final entries = entry.add(LoadWord(table, .word32));
    final keys = entry.offset(table, 4);
    final width = entry.add(MulI64(entries, entry.number(4)));
    final starts = entry.add(AddI64(keys, width));
    final slots = entry.offset(entry.add(AddI64(starts, width)), 4);
    entry.end = Jump(walk.edge([here]));

    final record = walk.parameters.single;
    walk.end = Branch(
      walk.add(SubI64(record, base)),
      frame.edge(),
      done.edge(),
    );
    final caller = frame.add(LoadWord(record, .word));
    final key = frame.add(SubI64(frame.add(LoadWord(record, .word, 8)), text));
    frame.end = Jump(search.edge([frame.number(0), entries]));

    final [lo, hi] = search.parameters;
    search.end = Branch(
      search.add(SignedLessI64(lo, hi)),
      probe.edge(),
      walk.edge([caller]),
    );
    final sum = probe.add(AddI64(lo, hi));
    final middle = probe.add(UnsignedDivideI64(sum, probe.number(2)));
    final probed = _word32(probe, keys, middle);
    probe.end = Branch(
      probe.add(SignedLessI64(probed, key)),
      search.edge([probe.offset(middle, 1), hi]),
      lower.edge(),
    );
    lower.end = Branch(
      lower.add(SignedLessI64(key, probed)),
      search.edge([lo, middle]),
      found.edge([middle]),
    );
    final index = found.parameters.single;
    final last = _word32(found, starts, found.offset(index, 1));
    found.end = Jump(slot.edge([_word32(found, starts, index)]));

    final at = slot.parameters.single;
    slot.end = Branch(
      slot.add(SignedLessI64(at, last)),
      root.edge(),
      walk.edge([caller]),
    );
    final address = root.add(SubI64(caller, _word32(root, slots, at)));
    final following = root.offset(at, 1);
    _visit(root, address, slot.edge([following]));
    return entry;
  }

  /// Pops objects off the work stack and visits their reference fields
  /// until it is empty. A popped object is newly marked, and then its lines
  /// are marked and its bytes counted, or remembered, and then it leaves the
  /// list.
  WordBlock _drain(WordBlock done) {
    final drain = f.block(), pop = f.block(), plain = f.block();
    final remembered = f.block(), marking = f.block(1), line = f.block();
    final fields = f.block(1), field = f.block(1), each = f.block();
    final top = drain.add(LoadWord(heap, .word, _workTop));
    drain.end = Branch(drain.add(SubI64(top, bottom)), pop.edge(), done.edge());
    final popped = pop.offset(top, -8);
    pop.add(StoreWord(heap, popped, .word, _workTop));
    final object = pop.add(LoadWord(popped, .word));
    final header = pop.add(LoadWord(object, classTagWidth));
    final mark = _markOf(pop, object);
    pop.end = Branch(
      pop.add(EqualI64(pop.add(LoadWord(mark, .byte)), pop.number(1))),
      plain.edge(),
      remembered.edge(),
    );
    remembered.add(StoreWord(mark, remembered.number(1), .byte));
    remembered.end = Jump(fields.edge([header]));

    final layout = plain.add(AddI64(layouts, _word32(plain, layouts, header)));
    final bytes = plain.add(
      MulI64(plain.add(LoadWord(layout, .word32)), plain.number(8)),
    );
    final traced = plain.add(LoadWord(heap, .word, _traced));
    plain.add(
      StoreWord(heap, plain.add(AddI64(traced, bytes)), .word, _traced),
    );
    final last = _lineMark(
      plain,
      plain.offset(plain.add(AddI64(object, bytes)), -1),
    );
    final first = _lineMark(plain, object);
    plain.end = Jump(marking.edge([last]));
    final lineMark = marking.parameters.single;
    marking.end = Branch(
      marking.add(SignedLessI64(first, lineMark)),
      fields.edge([header]),
      line.edge(),
    );
    line.add(StoreWord(lineMark, line.number(1), .byte));
    line.end = Jump(marking.edge([line.offset(lineMark, 1)]));

    final tag = fields.parameters.single;
    final described = fields.add(
      AddI64(layouts, _word32(fields, layouts, tag)),
    );
    final count = fields.add(LoadWord(described, .word32, 4));
    fields.end = Jump(field.edge([fields.number(0)]));
    final n = field.parameters.single;
    field.end = Branch(
      field.add(SignedLessI64(n, count)),
      each.edge(),
      drain.edge(),
    );
    final slot = _word32(each, each.offset(described, 8), n);
    final offset = each.add(MulI64(slot, each.number(8)));
    final address = each.offset(each.add(AddI64(object, offset)), 8);
    final following = each.offset(n, 1);
    _visit(each, address, field.edge([following]));
    return drain;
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
  void _visit(WordBlock at, ValueId address, Edge next) {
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
    final mark = _markOf(check, reference);
    check.end = Branch(check.add(LoadWord(mark, .byte)), next, push.edge());
    push.add(StoreWord(mark, push.number(1), .byte));
    _push(push, heap, reference);
    push.end = Jump(next);
  }
}
