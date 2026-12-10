part of '../dartc_runtime.dart';

/// Collects the young generation, and the old one when it has twice the
/// blocks that its last collection kept.
///
/// A young collection promotes what the stack's safepoints and the
/// remembered objects name, then what the promoted objects name until the
/// work stack is empty: each young object is promoted once. It then clears
/// the young generation, and doubles it while what it promoted exceeds an
/// eighth of it, so copying costs at most an eighth of allocating.
///
/// An old collection follows, when due, with the young generation empty: it
/// walks the stack again to mark what the safepoints name and then what
/// marked objects name, and sweeps. A stack word between this frame and the
/// stack base is a frame object, which holds no references.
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
  late final ValueId heap, here, base, young, end;

  LirFunction build() {
    final start = f.block(), first = f.block(), failed = f.block();
    final mapped = f.block(), minor = f.block(), drained = f.block();
    final old = f.block(), major = f.block(), finish = f.block();
    heap = start.add(DataAddress(heapState));
    here = start.add(FrameAddress());
    base = start.add(LoadWord(heap, .word));
    young = start.add(LoadWord(heap, .word, _young));
    end = start.add(LoadWord(heap, .word, _end));
    start.end = Branch(young, minor.edge(), first.edge());

    final block = _mapPages(first, pages, first.number(_blockBytes));
    first.end = Branch(
      first.add(EqualI64(block, first.number(-1))),
      failed.edge(),
      mapped.edge(),
    );
    _abort(failed, pages);
    _setYoung(mapped, block, mapped.number(_blockBytes));
    mapped.end = Return(mapped.number(0));

    // The remembered objects become the work stack, which is empty.
    final walk = _walk(_drain(drained));
    minor.add(StoreWord(heap, minor.number(0), .word, _marking));
    for (var word = 0; word < 24; word += 8) {
      final remembered = minor.add(LoadWord(heap, .word, _remembered + word));
      final work = minor.add(LoadWord(heap, .word, _work + word));
      minor.add(StoreWord(heap, remembered, .word, _work + word));
      minor.add(StoreWord(heap, work, .word, _remembered + word));
    }
    minor.end = Jump(walk.edge());
    final marking = drained.add(LoadWord(heap, .word, _marking));
    drained.end = Branch(marking, _sweep(finish).edge(), _reset(old).edge());

    if (everyAllocation) {
      old.end = Jump(major.edge());
    } else {
      final blocks = old.add(LoadWord(heap, .word, _blocks));
      final threshold = old.add(LoadWord(heap, .word, _threshold));
      final done = f.block();
      old.end = Branch(
        old.add(SignedLessI64(blocks, threshold)),
        done.edge(),
        major.edge(),
      );
      done.end = Return(done.number(0));
    }
    major.add(StoreWord(heap, major.number(1), .word, _marking));
    major.end = Jump(walk.edge());
    final count = finish.add(LoadWord(heap, .word, _blocks));
    finish.add(
      StoreWord(heap, finish.add(AddI64(count, count)), .word, _threshold),
    );
    finish.end = Return(finish.number(0));
    return f.finish();
  }

  void _setYoung(WordBlock block, ValueId start, ValueId bytes) {
    block.add(StoreWord(heap, start, .word, _young));
    block.add(StoreWord(heap, start, .word, _bump));
    final end = block.add(AddI64(start, bytes));
    block.add(StoreWord(heap, end, .word, _end));
    block.add(StoreWord(heap, end, .word, _allocationLimit));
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
    _visit(root, address, (b) => slot.edge([b.offset(at, 1)]));
    return entry;
  }

  /// Pops objects off the work stack and visits their reference fields
  /// until it is empty. A popped object is marked, remembered, or a copy
  /// just promoted; a remembered one leaves the list.
  WordBlock _drain(WordBlock done) {
    final drain = f.block(), pop = f.block(), marked = f.block();
    final plain = f.block(), remembered = f.block(), fields = f.block(1);
    final field = f.block(1), each = f.block();
    final top = drain.add(LoadWord(heap, .word, _workTop));
    final bottom = drain.add(LoadWord(heap, .word, _work));
    drain.end = Branch(drain.add(SubI64(top, bottom)), pop.edge(), done.edge());
    final popped = pop.offset(top, -8);
    pop.add(StoreWord(heap, popped, .word, _workTop));
    final object = pop.add(LoadWord(popped, .word));
    final header = pop.add(LoadWord(object, .word));
    pop.end = Branch(
      pop.add(SignedLessI64(header, pop.number(0))),
      marked.edge(),
      plain.edge(),
    );
    marked.end = Jump(fields.edge([marked.offset(header, _marked)]));
    plain.end = Branch(
      plain.add(SignedLessI64(header, plain.number(_rememberedBit))),
      fields.edge([header]),
      remembered.edge(),
    );
    final cleared = remembered.offset(header, -_rememberedBit);
    remembered.add(StoreWord(object, cleared, .word));
    remembered.end = Jump(fields.edge([cleared]));

    final tag = fields.parameters.single;
    final layouts = fields.add(DataAddress(heapLayouts));
    final layout = fields.add(AddI64(layouts, _word32(fields, layouts, tag)));
    final count = fields.add(LoadWord(layout, .word32, 4));
    fields.end = Jump(field.edge([fields.number(0)]));
    final n = field.parameters.single;
    field.end = Branch(
      field.add(SignedLessI64(n, count)),
      each.edge(),
      drain.edge(),
    );
    final slot = _word32(each, each.offset(layout, 8), n);
    final offset = each.add(MulI64(slot, each.number(8)));
    final address = each.offset(each.add(AddI64(object, offset)), 8);
    _visit(each, address, (b) => field.edge([b.offset(n, 1)]));
    return drain;
  }

  /// Promotes a young reference while collecting the young generation, and
  /// marks an old one while collecting the old generation.
  void _visit(WordBlock at, ValueId address, Edge Function(WordBlock) next) {
    final mark = f.block(), promote = f.block();
    final marking = at.add(LoadWord(heap, .word, _marking));
    at.end = Branch(marking, mark.edge(), promote.edge());
    _mark(mark, address, next);
    _promote(promote, address, next);
  }

  /// Replaces a young reference with its old copy.
  void _promote(WordBlock at, ValueId address, Edge Function(WordBlock) next) {
    final above = f.block(), move = f.block();
    final reference = at.add(LoadWord(address, .word));
    at.end = Branch(
      at.add(SignedLessI64(reference, young)),
      next(at),
      above.edge(),
    );
    above.end = Branch(
      above.add(SignedLessI64(reference, end)),
      move.edge(),
      next(above),
    );
    final moved = move.add(
      CallDirect(_promoteObject, [reference], signature: _returnsReference),
    );
    move.add(StoreWord(address, moved, .word));
    move.end = Jump(next(move));
  }

  /// Marks an old object the first time and pushes it on the work stack.
  void _mark(WordBlock at, ValueId address, Edge Function(WordBlock) next) {
    final inside = f.block(), outside = f.block(), check = f.block();
    final push = f.block();
    final reference = at.add(LoadWord(address, .word));
    at.end = Branch(reference, inside.edge(), next(at));
    inside.end = Branch(
      inside.add(SignedLessI64(reference, here)),
      check.edge(),
      outside.edge(),
    );
    outside.end = Branch(
      outside.add(SignedLessI64(reference, base)),
      next(outside),
      check.edge(),
    );
    final header = check.add(LoadWord(reference, .word));
    check.end = Branch(
      check.add(SignedLessI64(header, check.number(0))),
      next(check),
      push.edge(),
    );
    push.add(StoreWord(reference, push.offset(header, _marked), .word));
    final pushed = _push(f, push, heap, reference, _work);
    pushed.end = Jump(next(pushed));
  }

  /// Clears what the young generation used, and doubles it while what this
  /// collection promoted exceeds an eighth of it.
  WordBlock _reset(WordBlock next) {
    final reset = f.block(), size = f.block(1), sized = f.block();
    final remap = f.block(), failed = f.block(), mapped = f.block();
    final done = f.block();
    final bump = reset.add(LoadWord(heap, .word, _bump));
    reset.add(CallDirect(pages.clear, [young, reset.add(SubI64(bump, young))]));
    reset.add(StoreWord(heap, young, .word, _bump));
    final promoted = reset.add(LoadWord(heap, .word, _promoted));
    final needed = reset.add(MulI64(promoted, reset.number(8)));
    final capacity = reset.add(SubI64(end, young));
    reset.end = Jump(size.edge([capacity]));
    final bytes = size.parameters.single;
    size.end = Branch(
      size.add(SignedLessI64(bytes, needed)),
      size.edge([size.add(AddI64(bytes, bytes))]),
      sized.edge(),
    );
    sized.end = Branch(
      sized.add(SubI64(bytes, capacity)),
      remap.edge(),
      done.edge(),
    );
    remap.add(CallDirect(pages.unmap, [young, capacity]));
    final block = _mapPages(remap, pages, bytes);
    remap.end = Branch(
      remap.add(EqualI64(block, remap.number(-1))),
      failed.edge(),
      mapped.edge(),
    );
    _abort(failed, pages);
    _setYoung(mapped, block, bytes);
    mapped.end = Jump(done.edge());
    done.add(StoreWord(heap, done.number(0), .word, _promoted));
    done.end = Jump(next.edge());
    return reset;
  }
}
