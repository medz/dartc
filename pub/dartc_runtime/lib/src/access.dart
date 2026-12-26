part of '../dartc_runtime.dart';

const disposeHeap = Declaration(library: 'dartc:runtime', name: 'dispose');

/// Unmaps the heap of an isolate, which may come from an earlier one and not be
/// in use yet.
const dropHeap = Declaration(library: 'dartc:runtime', name: 'dropHeap');
const unmapPages = Declaration(library: 'libc', name: 'munmap');

/// The call takes the registers for the object and its former address.
const hashing = CallSignature(changes: 3);

/// The address that an object first had tells it from others. Its header says if
/// that is not where it is.
WordOp identityHash(ValueId object, ValueId Function(WordOp) add) {
  final first = add(CallDirect(hashAddress, [object], signature: hashing));
  final product = add(MulI64(first, add(ConstI64(0x9e3779b97f4a7c15))));
  return UnsignedDivideI64(product, add(ConstI64(1 << 34)));
}

/// The code only separates what a reference is from what a number is.
LirFunction _reinterpret(Declaration id, CallSignature signature) {
  final f = WordBuilder(id);
  final b = f.block(1);
  b.end = Return(b.parameters.single);
  return f.finish(signature: signature);
}

LirFunction _countCollections() {
  final f = WordBuilder(countCollections);
  final b = f.block();
  final heap = b.add(DataAddress(heapState));
  b.end = Return(b.add(LoadWord(heap, .word, _collections)));
  return f.finish();
}

extension WordMemory on WordBlock {
  ValueId sum(ValueId a, ValueId b) => add(AddI64(a, b));
  ValueId less(ValueId a, ValueId b) => add(SignedLessI64(a, b));
  ValueId scaled(ValueId offset, int width) =>
      add(MulI64(offset, number(width)));
  ValueId shiftedRight(ValueId value, int bits) =>
      add(ShiftRightI64(value, bits));
  ValueId distance(ValueId base, ValueId address) => add(SubI64(address, base));
  ValueId advance(ValueId base, ValueId index, int stride) =>
      add(SubProductI64(base, index, number(-stride)));

  ValueId larger(ValueId a, ValueId b) => add(SelectI64(less(a, b), b, a));

  ValueId smaller(ValueId a, ValueId b) => add(SelectI64(less(a, b), a, b));

  /// The chunks for [size] bytes in bytes, or [most] if that is less.
  ValueId chunks(ValueId size, {int? most}) {
    var count = add(
      UnsignedDivideI64(offset(size, _chunk - 1), number(_chunk)),
    );
    if (most != null) count = smaller(count, number(most ~/ _chunk));
    return scaled(count, _chunk);
  }

  ValueId alignedBytes(ValueId size, {int header = 0}) =>
      add(AndI64(offset(size, header + 7), number(-8)));

  /// Heap bounds are word aligned. Rotating a candidate by three leaves
  /// any low tag bits above every valid word offset.
  ValueId wordIndex(ValueId start, ValueId address) =>
      add(RotateRightI64(distance(start, address), 3));

  ValueId contains(ValueId base, ValueId end, ValueId address) =>
      add(UnsignedLessI64(wordIndex(base, address), wordIndex(base, end)));

  ValueId word32(ValueId base, ValueId index) =>
      add(LoadWord(sum(base, add(MulI64(index, number(4)))), .word32));

  ValueId plan(ValueId object, [ValueId? table]) {
    table ??= add(DataAddress(heapLayouts));
    final tag = add(LoadWord(object, heapFormat.tagWidth));
    return sum(table, word32(table, tag));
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
    return sum(fixed, add(MulI64(stride, elements(object, stride))));
  }
}

LirFunction _contains(HeapPlan plan) {
  final f = WordBuilder(inArena);
  final b = f.block(1);
  final h = b.add(DataAddress(heapState));
  final base = b.add(LoadWord(h, .word, _start));
  final end = b.add(LoadWord(h, .word, plan._rootless ? _limit : _end));
  b.end = Return(b.contains(base, end, b.parameters.single));
  return f.finish();
}

LirFunction _sizeOf(_Features features) {
  final f = WordBuilder(sizeOfInstance), b = f.block(1);
  final object = b.parameters.single, layout = b.plan(object);
  final count = b.add(LoadWord(layout, .word32, 4));
  final stride = features.inline
      ? b.add(LoadWord(b.details(layout, count), .word32))
      : b.number(0);
  b.end = Return(b.extent(layout, object, stride));
  return f.finish();
}

LirFunction _tableOfLayouts() {
  final f = WordBuilder(layoutTable), b = f.block();
  b.end = Return(b.add(DataAddress(heapLayouts)));
  return f.finish();
}

LirFunction _dispose(Declaration id, int bytes) {
  final f = WordBuilder(id);
  final b = f.block(), release = f.block(), done = f.block();
  final heap = b.add(DataAddress(heapState));
  final start = b.read(heap, id == dropHeap ? _held : _start);
  b.end = Branch(start, release.edge(), done.edge());
  release.add(CallDirect(unmapPages, [start, release.number(bytes)]));
  release.end = Jump(done.edge());
  done.end = Return(done.number(0));
  return f.finish();
}
