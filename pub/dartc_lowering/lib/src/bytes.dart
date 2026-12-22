part of '../dartc_lowering.dart';

extension on _Lowering {
  WordOp? _byteOperation(ValueId id, ByteListOp op) => switch (op) {
    NewByteList(:final classTag, :final length) => _bytes(classTag, length),
    ReadByte(:final list, :final index) => LoadWord(
      _element(list, index),
      .byte,
    ),
    WriteByte(:final list, :final index, :final value) => StoreWord(
      _element(list, index),
      value,
      .byte,
    ),
  };

  WordOp _bytes(int tag, ValueId length) =>
      _storage(allocateBytes, _number(tag), length);

  WordOp _storage(Declaration service, ValueId tag, ValueId length) =>
      CallDirect(
        service,
        [tag, length],
        signature: const CallSignature(returnsReference: true),
        collects: true,
      );

  ValueId _down(ValueId v, int bits) => _add(ShiftRightI64(v, bits));

  ValueId _payload(ValueId list) => _offset(list, heapFormat.payload);

  // A payload pointer is stable, but the collector must see its owner
  // across any intervening call. Only the header address is a root.
  ValueId _byteBase(ValueId list) {
    _add(RetainReference(list));
    return _payloads[list] ?? _payload(list);
  }

  ValueId _element(ValueId list, ValueId index) =>
      _add(AddI64(_byteBase(list), index));
}
