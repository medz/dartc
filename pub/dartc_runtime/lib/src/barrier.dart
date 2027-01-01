part of '../dartc_runtime.dart';

/// The registers for the object, the list and its end. Every reference store
/// may lead to this call, and its caller has no others to save.
const _remembering = CallSignature(changes: 3);

/// To find a part takes all that belong to the caller on Windows.
const _rememberingPart = CallSignature(changes: 5);

/// Tells the collector that a reference was stored into [object].
CallDirect remember(ValueId object) =>
    CallDirect(rememberStore, [object], signature: _remembering);

/// What a call of `lib/dart/barrier.dart` leaves as it is.
final barrierSignatures = {
  rememberStore: _remembering,
  rememberElement: _rememberingPart,
};

/// Tells the collector that a reference was stored into [array] at [index].
CallDirect rememberPart(ValueId array, ValueId index) =>
    CallDirect(rememberElement, [array, index], signature: _rememberingPart);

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
