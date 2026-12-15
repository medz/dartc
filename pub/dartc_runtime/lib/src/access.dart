part of '../dartc_runtime.dart';

const hashAddress = (library: 'dartc:runtime', name: 'hashAddress');
const inArena = (library: 'dartc:runtime', name: 'inArena');
const sizeOfInstance = (library: 'dartc:runtime', name: 'size');
const numberOfPointers = (library: 'dartc:runtime', name: 'pointers');
const pointerOffset = (library: 'dartc:runtime', name: 'offset');
const deferredOffset = (library: 'dartc:runtime', name: 'deferred');
const selfContained = (library: 'dartc:runtime', name: 'selfContained');
const hasAttachment = (library: 'dartc:runtime', name: 'hasAttachment');
const copyPayload = (library: 'dartc:runtime', name: 'copyPayload');
const disposeHeap = (library: 'dartc:runtime', name: 'dispose');
const _unmap = (library: 'libc', name: 'munmap');

/// A non-moving address gives stable identity without writing the header,
/// including for constants in a read-only mapping.
LirFunction _identity() {
  final f = WordBuilder(hashAddress);
  final b = f.block(1);
  final product = b.add(
    MulI64(b.parameters.single, b.number(0x9e3779b97f4a7c15)),
  );
  b.end = Return(b.add(UnsignedDivideI64(product, b.number(1 << 34))));
  return f.finish();
}

extension _Memory on WordBlock {
  ValueId scaled(ValueId offset, int width) =>
      add(MulI64(offset, number(width)));
  ValueId distance(ValueId base, ValueId address) => add(SubI64(address, base));
  ValueId advance(ValueId base, ValueId index, int stride) =>
      add(SubProductI64(base, index, number(-stride)));

  ValueId larger(ValueId a, ValueId b) =>
      add(SelectI64(add(SignedLessI64(a, b)), b, a));

  ValueId smaller(ValueId a, ValueId b) =>
      add(SelectI64(add(SignedLessI64(a, b)), a, b));

  ValueId chunks(ValueId size) => scaled(
    add(UnsignedDivideI64(offset(size, _chunk - 1), number(_chunk))),
    _chunk,
  );

  ValueId alignedBytes(ValueId size) =>
      scaled(add(UnsignedDivideI64(offset(size, 7), number(8))), 8);

  /// With 32-byte granules a rotated distance checks both bounds and
  /// alignment. Invalid low bits land above every possible line index.
  ValueId lineIndex(
    ValueId start,
    ValueId address, {
    bool checkAlignment = false,
  }) {
    final bytes = distance(start, address);
    if (!checkAlignment) return add(UnsignedDivideI64(bytes, number(_granule)));
    return add(
      UnsignedDivideI64(add(RotateRightI64(bytes, 3)), number(_granule ~/ 8)),
    );
  }

  ValueId containsIndex(
    ValueId heap,
    ValueId base,
    ValueId end,
    ValueId index,
    bool reuse,
  ) {
    final low = lineIndex(base, end);
    if (!reuse) return add(SignedLessI64(index, low));
    final back = add(LoadWord(heap, .word, _back));
    final first = lineIndex(base, back);
    final cap = add(SelectI64(end, number(_reserve ~/ _granule), number(0)));
    return inParts(index, low, first, cap);
  }

  // The two frontiers never cross. The interval containing an index
  // determines which exclusive upper bound it must satisfy.
  ValueId inParts(ValueId index, ValueId low, ValueId high, ValueId cap) {
    final first = add(SignedLessI64(index, high));
    final bound = add(SelectI64(first, low, cap));
    return add(SignedLessI64(index, bound));
  }

  ValueId plan(ValueId object) {
    final table = add(DataAddress(heapLayouts));
    final tag = add(LoadWord(object, heapFormat.tagWidth));
    return add(AddI64(table, _word32(this, table, tag)));
  }

  ValueId details(ValueId layout, ValueId count) =>
      advance(offset(layout, 8), count, 4);

  /// The count word is present only on objects with inline storage.
  ValueId elements(ValueId object, ValueId stride) => add(
    LoadWord(
      add(SelectI64(stride, offset(object, heapFormat.count), object)),
      .word,
    ),
  );

  ValueId extent(ValueId layout, ValueId object, ValueId stride) {
    final fixed = add(LoadWord(layout, .word32));
    return add(AddI64(fixed, add(MulI64(stride, elements(object, stride)))));
  }
}

LirFunction _contains(HeapStorage storage) {
  final f = WordBuilder(inArena);
  final b = f.block(1);
  final h = b.add(DataAddress(heapState));
  final base = b.add(LoadWord(h, .word, _start));
  final address = b.parameters.single;
  if (storage._rootless) {
    // A single grant can end partway through a mark granule.
    final end = b.add(LoadWord(h, .word, _limit));
    final offset = b.distance(base, address);
    ValueId words(ValueId x) => b.add(UnsignedDivideI64(x, b.number(8)));
    final inside = b.add(
      SignedLessI64(words(offset), words(b.distance(base, end))),
    );
    final unaligned = b.add(AndI64(offset, b.number(7)));
    b.end = Return(b.add(SelectI64(unaligned, b.number(0), inside)));
  } else {
    final end = b.add(LoadWord(h, .word, _end));
    final index = b.lineIndex(base, address, checkAlignment: true);
    b.end = Return(b.containsIndex(h, base, end, index, storage.indexed));
  }
  return f.finish();
}

/// Inspect an object's trace plan, including the variable tail. Isolate
/// messages use the same offsets for enumerating and restoring edges.
LirFunction _query(Declaration service, _Features features) {
  final f = WordBuilder(service);
  final entry = f.block(
    service == numberOfPointers ||
            service == pointerOffset ||
            service == deferredOffset
        ? 2
        : 1,
  );
  final object = entry.parameters.first;
  final layout = entry.plan(object);
  final count = entry.add(LoadWord(layout, .word32, 4));
  final extra = entry.details(layout, count);
  final stride = features.inline
      ? entry.add(LoadWord(extra, .word32))
      : entry.number(0);
  late final observers = features.weak
      ? entry.add(LoadWord(extra, .word32, 4))
      : entry.number(0);
  late final strong = entry.add(
    SelectI64(
      entry.add(EqualI64(stride, entry.number(8))),
      entry.add(AddI64(count, entry.elements(object, stride))),
      count,
    ),
  );
  if (service == deferredOffset) {
    if (features.weak) {
      final index = entry.parameters.last;
      final hit = f.block(), miss = f.block();
      entry.end = Branch(
        entry.add(SignedLessI64(index, observers)),
        hit.edge(),
        miss.edge(),
      );
      hit.end = Return(_word32(hit, hit.offset(extra, 8), index));
      miss.end = Return(miss.number(0));
    } else {
      entry.end = Return(entry.number(0));
    }
  } else if (service == sizeOfInstance) {
    entry.end = Return(entry.extent(layout, object, stride));
  } else if (service == hasAttachment) {
    entry.end = Return(entry.add(EqualI64(observers, entry.number(3))));
  } else if (service == selfContained) {
    final fields = entry.add(AddI64(count, observers));
    final total = entry.add(AddI64(fields, stride));
    entry.end = Return(entry.add(EqualI64(total, entry.number(0))));
  } else if (service == numberOfPointers) {
    final all = entry.add(AddI64(strong, observers));
    entry.end = Return(
      entry.add(SelectI64(entry.parameters.last, all, strong)),
    );
  } else {
    _pointerAt(f, entry, layout, count, extra, features.weak ? strong : null);
  }
  return f.finish();
}

/// Strong fields and inline references come first. Message decoding
/// visits the deferred entries as well, after allocating every object.
void _pointerAt(
  WordBuilder f,
  WordBlock entry,
  ValueId layout,
  ValueId count,
  ValueId extra,
  ValueId? strong,
) {
  final index = entry.parameters.last;
  final field = f.block(), more = f.block();
  entry.end = Branch(
    entry.add(SignedLessI64(index, count)),
    field.edge(),
    more.edge(),
  );
  field.end = Return(_word32(field, field.offset(layout, 8), index));
  var tail = more;
  if (strong != null) {
    final weak = f.block();
    tail = f.block();
    more.end = Branch(
      more.add(SignedLessI64(index, strong)),
      tail.edge(),
      weak.edge(),
    );
    final i = weak.add(SubI64(index, strong));
    weak.end = Return(_word32(weak, weak.offset(extra, 8), i));
  }
  tail.end = Return(
    tail.offset(
      tail.scaled(tail.add(SubI64(index, count)), 8),
      heapFormat.payload,
    ),
  );
}

/// Copy only the scalar payload from a message. An encoded edge is not a
/// root. Clear such words before allowing another allocation.
LirFunction _clonePayload(_Features features) {
  final f = WordBuilder(copyPayload);
  final entry = f.block(2), copy = f.block(1), word = f.block();
  final fields = f.block(), slots = f.block(1), clear = f.block();
  final done = f.block();
  final [from, bytes] = entry.parameters;
  final tag = entry.add(LoadWord(from, heapFormat.tagWidth));
  final object = entry.add(
    CallDirect(
      allocateInitialized,
      [tag, bytes],
      collects: true,
      signature: _returnsReference,
    ),
  );
  final plan = entry.plan(from);
  final count = entry.add(LoadWord(plan, .word32, 4));
  final details = entry.details(plan, count);
  final stride = features.inline
      ? entry.add(LoadWord(details, .word32))
      : entry.number(0);
  final array = entry.add(EqualI64(stride, entry.number(8)));
  final limit = entry.add(
    SelectI64(array, entry.number(heapFormat.payload), bytes),
  );
  entry.end = Jump(copy.edge([entry.number(8)]));
  final i = copy.parameters.single;
  copy.end = Branch(
    copy.add(SignedLessI64(i, limit)),
    word.edge(),
    fields.edge(),
  );
  final value = word.add(LoadWord(word.add(AddI64(from, i)), .word));
  word.add(StoreWord(word.add(AddI64(object, i)), value, .word));
  word.end = Jump(copy.edge([word.offset(i, 8)]));
  final start = fields.offset(plan, 8);
  fields.end = Jump(slots.edge([start]));
  final slot = slots.parameters.single;
  slots.end = Branch(
    slots.add(SignedLessI64(slot, details)),
    clear.edge(),
    done.edge(),
  );
  final offset = clear.add(LoadWord(slot, .word32));
  clear.add(
    StoreWord(clear.add(AddI64(object, offset)), clear.number(0), .word),
  );
  clear.end = Jump(slots.edge([clear.offset(slot, 4)]));
  if (features.weak) {
    final test = f.block(1), weak = f.block(), finish = f.block();
    final length = done.add(LoadWord(details, .word32, 4));
    done.end = Jump(test.edge([done.number(0)]));
    final n = test.parameters.single;
    test.end = Branch(
      test.add(SignedLessI64(n, length)),
      weak.edge(),
      finish.edge(),
    );
    final offset = _word32(weak, weak.offset(details, 8), n);
    weak.add(
      StoreWord(weak.add(AddI64(object, offset)), weak.number(0), .word),
    );
    weak.end = Jump(test.edge([weak.offset(n, 1)]));
    finish.end = Return(object);
  } else {
    done.end = Return(object);
  }
  return f.finish(signature: _returnsReference);
}

LirFunction _dispose(int bytes) {
  final f = WordBuilder(disposeHeap);
  final b = f.block(), release = f.block(), done = f.block();
  final heap = b.add(DataAddress(heapState));
  final start = b.add(LoadWord(heap, .word, _start));
  b.end = Branch(start, release.edge(), done.edge());
  release.add(CallDirect(_unmap, [start, release.number(bytes)]));
  release.end = Jump(done.edge());
  done.end = Return(done.number(0));
  return f.finish();
}
