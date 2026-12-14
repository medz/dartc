part of '../dartc_runtime.dart';

/// Adds a marked object, which a young collection does not visit, to the
/// remembered list once after a reference is stored into it.
LirFunction _remember() {
  final f = WordBuilder(rememberStore);
  final start = f.block(1), add = f.block(), done = f.block();
  final object = start.parameters.single;
  final heap = start.add(DataAddress(heapState));
  final barrier = writeBarrier(start.add, heap, object);
  start.end = Branch(barrier.needed, add.edge(), done.edge());
  barrier.record(add.add);
  add.end = Jump(done.edge());
  done.end = Return(done.number(0));
  return f.finish();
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
