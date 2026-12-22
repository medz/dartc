part of '../dartc_runtime.dart';

/// The registers for the object, the list and its end. Every reference store
/// may lead to this call, and its caller has no others to save.
const _remembering = CallSignature(changes: 3);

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
