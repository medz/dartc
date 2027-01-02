part of '../dartc_runtime.dart';

const disposeHeap = Declaration(library: 'dartc:runtime', name: 'dispose');

/// Unmaps the heap of an isolate, which may come from an earlier one and not be
/// in use yet.
const dropHeap = Declaration(library: 'dartc:runtime', name: 'dropHeap');
const unmapPages = Declaration(library: 'libc', name: 'munmap');

/// The call takes the registers for the object and its former address.
const hashing = CallSignature(changes: 3);

/// The address that an object first had tells it from others. Its header says if
/// that is not where it is. In a program without a heap no object [moves].
WordOp identityHash(
  ValueId object,
  ValueId Function(WordOp) add, {
  required bool moves,
}) {
  final first = moves
      ? add(CallDirect(hashAddress, [object], signature: hashing))
      : object;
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
  final heap = b.data(heapState);
  b.end = Return(b.read(heap, _collections));
  return f.finish();
}

extension WordMemory on WordBlock {
  ValueId sum(ValueId a, ValueId b) => add(AddI64(a, b));
  ValueId less(ValueId a, ValueId b) => add(SignedLessI64(a, b));
  ValueId minus(ValueId a, ValueId b) => add(SubI64(a, b));
  ValueId minusProduct(ValueId a, ValueId b, ValueId c) =>
      add(SubProductI64(a, b, c));
  ValueId times(ValueId a, ValueId b) => add(MulI64(a, b));
  ValueId divided(ValueId a, ValueId b) => add(UnsignedDivideI64(a, b));
  ValueId both(ValueId a, ValueId b) => add(AndI64(a, b));
  ValueId either(ValueId a, ValueId b) => add(OrI64(a, b));
  ValueId differs(ValueId a, ValueId b) => add(XorI64(a, b));
  ValueId equal(ValueId a, ValueId b) => add(EqualI64(a, b));
  ValueId below(ValueId a, ValueId b) => add(UnsignedLessI64(a, b));
  ValueId shiftedLeft(ValueId value, ValueId bits) =>
      add(ShiftLeftI64(value, bits));

  /// The first of two values if [test] is not zero, and otherwise the second.
  ValueId choose(ValueId test, ValueId a, ValueId b) =>
      add(SelectI64(test, a, b));
  ValueId data(String symbol) => add(DataAddress(symbol));
  ValueId load(ValueId base, AccessWidth width, [int at = 0]) =>
      add(LoadWord(base, width, at));
  void store(ValueId base, ValueId value, AccessWidth width, [int at = 0]) =>
      add(StoreWord(base, value, width, at));

  void branch(ValueId test, WordBlock then, WordBlock otherwise) =>
      end = Branch(test, then.edge(), otherwise.edge());
  void fork(ValueId test, Edge then, Edge otherwise) =>
      end = Branch(test, then, otherwise);
  void jump(WordBlock next, [List<ValueId>? args]) =>
      end = Jump(next.edge(args));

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
  final h = b.data(heapState);
  final base = b.read(h, _start);
  final end = b.read(h, plan._rootless ? _limit : _end);
  b.end = Return(b.contains(base, end, b.parameters.single));
  return f.finish();
}

LirFunction _sizeOf(_Features features) {
  final f = WordBuilder(sizeOfInstance), b = f.block(1);
  final object = b.parameters.single, layout = b.plan(object);
  final count = b.load(layout, .word32, 4);
  final stride = features.inline
      ? b.load(b.details(layout, count), .word32)
      : b.number(0);
  b.end = Return(b.extent(layout, object, stride));
  return f.finish();
}

/// Allocates a fresh instance with the receiver's tag and size, then copies
/// its payload words. The receiver stays live as a reference parameter across
/// [allocateObject] so moving collections relocate it before the copy loop.
LirFunction _cloneObject(_Features features) {
  final f = WordBuilder(cloneObject), entry = f.block(1);
  final receiver = entry.parameters.single;
  final table = entry.data(heapLayouts);
  final tag = entry.load(receiver, heapFormat.tagWidth);
  final layout = entry.sum(table, entry.word32(table, tag));
  final ValueId bytes;
  if (features.inline) {
    final count = entry.load(layout, .word32, 4);
    final stride = entry.load(entry.details(layout, count), .word32);
    bytes = entry.alignedBytes(entry.extent(layout, receiver, stride));
  } else {
    bytes = entry.load(layout, .word32);
  }
  final clone = entry.add(_allocation(tag, bytes));
  final start = entry.number(heapFormat.offsetOf(0));
  final loop = f.block(1), done = f.block();
  entry.fork(entry.below(start, bytes), loop.edge([start]), done.edge());
  final at = loop.parameters.single;
  final word = loop.load(loop.sum(receiver, at), .word);
  loop.store(loop.sum(clone, at), word, .word);
  final next = loop.offset(at, 8);
  loop.fork(loop.below(next, bytes), loop.edge([next]), done.edge());
  done.end = Return(clone);
  return f.finish(
    signature: const CallSignature(references: {0}, returnsReference: true),
  );
}

LirFunction _tableOfLayouts() {
  final f = WordBuilder(layoutTable), b = f.block();
  b.end = Return(b.data(heapLayouts));
  return f.finish();
}

LirFunction _dispose(Declaration id, int bytes) {
  final f = WordBuilder(id);
  final b = f.block(), release = f.block(), done = f.block();
  final heap = b.data(heapState);
  final start = b.read(heap, id == dropHeap ? _held : _start);
  b.branch(start, release, done);
  release.call(unmapPages, [start, release.number(bytes)]);
  release.jump(done);
  done.end = Return(done.number(0));
  return f.finish();
}
