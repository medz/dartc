part of '../dartc_lowering.dart';

extension on _Lowering {
  WordOp? _byteOperation(ValueId id, ByteListOp op) => switch (op) {
    NewByteList(
      storage: .heap,
      :final classTag,
      :final length,
      :final cleared,
      :final named,
    ) =>
      _storage(
        switch ((cleared, named)) {
          (true, true) => allocateBuffer,
          (false, true) => allocateUnsetBuffer,
          (true, false) => allocateBytes,
          (false, false) => allocateUnset,
        },
        _number(classTag),
        length,
      ),
    NewByteList(:final classTag, :final length, :final cleared) => _frameBytes(
      id,
      classTag,
      _bounds.literal(length)!,
      cleared: cleared,
    ),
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

  Null _frameBytes(ValueId id, int tag, int length, {required bool cleared}) {
    _definitions.add((id, StackSpace(heapFormat.payload + length)));
    _add(StoreWord(id, _number(tag), .word));
    _add(StoreWord(id, _number(length), .word, heapFormat.count));
    if (!cleared) return;
    if (length <= _inlineBytes) {
      final zero = _number(0);
      for (final (width, at) in _pieces(length)) {
        _add(StoreWord(id, zero, width, heapFormat.payload + at));
      }
    } else {
      _add(CallDirect(fillBytes, [_payload(id), _number(0), _number(length)]));
    }
  }

  WordOp _storage(Declaration service, ValueId tag, ValueId length) =>
      CallDirect(
        service,
        [tag, length],
        signature: const CallSignature(returnsReference: true),
        collects: true,
      );

  ValueId _half(ValueId v) => _add(ShiftRightI64(v, 1));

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
