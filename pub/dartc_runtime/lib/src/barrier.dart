part of '../dartc_runtime.dart';

/// The registers for the object, the list and its end. Every reference store
/// may lead to this call, and its caller has no others to save.
const _remembering = CallSignature(changes: 3);

/// To find a part takes all that belong to the caller on Windows.
const _rememberingPart = CallSignature(changes: 5);

/// Tells the collector that a reference was stored into [object].
CallDirect remember(ValueId object) =>
    CallDirect(rememberStore, [object], signature: _remembering);

/// Adds a marked object, which a young collection does not visit, to the
/// remembered list once after a reference is stored into it.
LirFunction _remember() {
  final f = WordBuilder(rememberStore);
  final start = f.block(1), push = f.block(), done = f.block();
  _afterStore(start, start.parameters.single, push, done.edge());
  done.end = Return(done.number(0));
  return f.finish(signature: _remembering);
}

/// The bytes of an array that are remembered together, and the least that an
/// array takes whose parts are.
const _part = 1 << 10, _parted = 4 * _part;

/// Tells the address of a word that has an end from an end.
const _ends = 2;

/// Adds the part of a marked array in which an element was stored to the
/// remembered list, once. A short array is remembered as a whole.
///
/// The marks of a wide object use the words for its two ends and the second
/// one. Of those between, one tells for each part where it ends if it is
/// remembered. The list then has two words for it, as if a trace had left its
/// elements: the address of that word, with the bit [_ends] set, in the place of
/// the end, and where the part begins with the lowest bit set.
LirFunction _rememberPart(bool parts, {required bool whole}) {
  final f = WordBuilder(rememberElement);
  final start = f.block(2), old = f.block(), done = f.block();
  final all = f.block();
  final [array, index] = start.parameters;
  final heap = start.add(DataAddress(heapState));
  final barrier = writeBarrier(start.add, heap, array);
  start.end = Branch(barrier.needed, old.edge(), done.edge());
  if (whole) {
    all.end = Return(all.add(remember(array)));
  } else {
    barrier.record(all.add);
    all.end = Jump(done.edge());
  }
  done.end = Return(done.number(0));
  if (!parts) {
    old.end = Jump(all.edge());
    return f.finish(signature: _rememberingPart);
  }
  final wide = f.block(), add = f.block();
  old.end = Branch(
    old.less(old.read(array, heapFormat.count), old.number(_parted ~/ 8)),
    all.edge(),
    wide.edge(),
  );
  final base = wide.read(heap, _start);
  final part = wide.shiftedRight(index, 7);
  final word = wide.sum(wide.shiftedRight(wide.distance(base, array), 9), part);
  // Past the words for the first end and for what lies between.
  final mark = wide.add(
    SubProductI64(wide.offset(base, _work - 8 * 3), word, wide.number(8)),
  );
  wide.end = Branch(wide.read(mark, 0), done.edge(), add.edge());
  final from = add.advance(array, part, _part);
  // Read again, since no register is left to keep it in.
  final last = add.advance(array, add.read(array, heapFormat.count), 8);
  final end = add.smaller(add.offset(from, _part), last);
  add.write(mark, 0, add.offset(end, heapFormat.payload));
  final top = add.read(heap, _workTop);
  add.write(top, 0, add.offset(mark, _ends));
  add.write(top, 8, add.offset(from, heapFormat.payload + 1));
  add.write(heap, _workTop, add.offset(top, 16));
  add.end = Jump(done.edge());
  return f.finish(signature: _rememberingPart);
}

/// Tells the collector that a reference was stored into [array] at [index].
CallDirect rememberPart(ValueId array, ValueId index) =>
    CallDirect(rememberElement, [array, index], signature: _rememberingPart);

/// Only stores to managed objects can create a remembered edge.
void _afterStore(WordBlock store, ValueId object, WordBlock? push, Edge next) {
  if (push == null) {
    store.end = Jump(next);
    return;
  }
  final heap = store.add(DataAddress(heapState));
  final barrier = writeBarrier(store.add, heap, object);
  store.end = Branch(barrier.needed, push.edge(), next);
  barrier.record(push.add);
  push.end = Jump(next);
}

/// The mark check and the cold edge of a reference store. Small leaf
/// functions can keep the store and its barrier in the same frame.
({ValueId needed, void Function(ValueId Function(WordOp)) record}) writeBarrier(
  ValueId Function(WordOp) add,
  ValueId heap,
  ValueId object,
) {
  return (
    needed: add(LoadWord(object, .byte, _armed)),
    record: (emit) {
      emit(StoreWord(object, emit(ConstI64(0)), .byte, _armed));
      _push(emit, heap, object);
    },
  );
}

/// Pushes [object] on the work stack.
void _push(ValueId Function(WordOp) add, ValueId heap, ValueId object) {
  final top = add(LoadWord(heap, .word, _workTop));
  add(StoreWord(top, object, .word));
  add(StoreWord(heap, add(AddI64(top, add(ConstI64(8)))), .word, _workTop));
}
