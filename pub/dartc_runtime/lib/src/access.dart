part of '../dartc_runtime.dart';

const hashAddress = (library: 'dartc:runtime', name: 'hashAddress');
const inArena = (library: 'dartc:runtime', name: 'inArena');
const sizeOfInstance = (library: 'dartc:runtime', name: 'size');
const numberOfPointers = (library: 'dartc:runtime', name: 'pointers');
const pointerOffset = (library: 'dartc:runtime', name: 'offset');
const deferredOffset = (library: 'dartc:runtime', name: 'deferred');
const hasBytePayload = (library: 'dartc:runtime', name: 'inlineBytes');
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
      add(AddI64(base, scaled(index, stride)));

  ValueId chunks(ValueId size) => scaled(
    add(UnsignedDivideI64(offset(size, _chunk - 1), number(_chunk))),
    _chunk,
  );

  ValueId alignedBytes(ValueId size) =>
      scaled(add(UnsignedDivideI64(offset(size, 7), number(8))), 8);

  /// A word belongs to this arena only at a naturally aligned address.
  ValueId remainder(ValueId address) {
    final scale = number(8);
    return add(
      SubProductI64(address, add(UnsignedDivideI64(address, scale)), scale),
    );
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

LirFunction _contains() {
  final f = WordBuilder(inArena);
  final b = f.block(1), test = f.block(), out = f.block();
  final object = b.parameters.single;
  final h = b.add(DataAddress(heapState));
  final base = b.add(LoadWord(h, .word, _start));
  b.end = Branch(b.add(SignedLessI64(object, base)), out.edge(), test.edge());
  final end = test.add(LoadWord(h, .word, _end));
  final inside = test.add(SignedLessI64(object, end));
  test.end = Return(
    test.add(SelectI64(test.remainder(object), test.number(0), inside)),
  );
  out.end = Return(out.number(0));
  return f.finish();
}

/// Inspect an object's trace plan, including the variable tail. Isolate
/// messages use the same offsets for enumerating and restoring edges.
LirFunction _query(Declaration service, _Features features) {
  final f = WordBuilder(service);
  final entry = f.block(
    service == pointerOffset || service == deferredOffset ? 2 : 1,
  );
  final object = entry.parameters.first;
  final layout = entry.plan(object);
  final count = entry.add(LoadWord(layout, .word32, 4));
  final extra = entry.details(layout, count);
  final stride = features.inline
      ? entry.add(LoadWord(extra, .word32))
      : entry.number(0);
  if (service == deferredOffset) {
    if (features.weak) {
      final index = entry.parameters.last;
      final hit = f.block(), miss = f.block();
      final n = entry.add(LoadWord(extra, .word32, 4));
      entry.end = Branch(
        entry.add(SignedLessI64(index, n)),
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
  } else if (service == hasBytePayload) {
    entry.end = Return(entry.add(EqualI64(stride, entry.number(1))));
  } else if (service == numberOfPointers) {
    final array = entry.add(EqualI64(stride, entry.number(8)));
    final total = entry.add(AddI64(count, entry.elements(object, stride)));
    entry.end = Return(entry.add(SelectI64(array, total, count)));
  } else {
    final index = entry.parameters.last;
    final field = f.block(), tail = f.block();
    entry.end = Branch(
      entry.add(SignedLessI64(index, count)),
      field.edge(),
      tail.edge(),
    );
    field.end = Return(_word32(field, field.offset(layout, 8), index));
    tail.end = Return(
      tail.offset(
        tail.scaled(tail.add(SubI64(index, count)), 8),
        heapFormat.payload,
      ),
    );
  }
  return f.finish();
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
      allocateObject,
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

LirFunction _dispose() {
  final f = WordBuilder(disposeHeap);
  final b = f.block(), release = f.block(), done = f.block();
  final heap = b.add(DataAddress(heapState));
  final start = b.add(LoadWord(heap, .word, _start));
  b.end = Branch(start, release.edge(), done.edge());
  release.add(CallDirect(_unmap, [start, release.number(_mapped)]));
  release.end = Jump(done.edge());
  done.end = Return(done.number(0));
  return f.finish();
}
