part of '../dartc_lowering.dart';

extension on _Lowering {
  WordOp? _arrayOperation(ValueId id, ArrayOp op) => switch (op) {
    NewArray(:final classTag, :final length, reference: true) => _storage(
      allocateReferences,
      _number(classTag),
      length,
    ),
    NewArray(:final classTag, :final length) => _bytes(
      classTag,
      _wordBytes(length),
    ),
    ExtendArray() => _extend(id, op),
    ReadElement() => _readElement(op),
    WriteElement() => _writeElement(id, op),
    ElementCount(:final array, :final bytes) => _count(array, bytes),
    MoveElements() => _move(id, op),
    ClearElements(:final array, :final start, :final count) => _onSpans([
      array,
    ], CallDirect(fillBytes, [_place(array, start), _number(0), _size(count)])),
  };

  WordOp _count(ValueId array, int bytes) {
    final count = LoadWord(array, .word, heapFormat.count);
    return bytes == 1 ? count : ShiftRightI64(_add(count), bytes.bitLength - 1);
  }

  ValueId _size(ValueId count) => _add(MulI64(count, _number(8)));

  ValueId _place(ValueId array, ValueId index) =>
      _add(SubProductI64(_payload(array), index, _number(-8)));

  // The elements may be younger than the array that they come to.
  Null _move(ValueId id, MoveElements op) {
    final MoveElements(:to, :from) = op;
    final arguments = [
      _place(to, op.at),
      _place(from, op.start),
      _size(op.count),
    ];
    _definitions.add((
      id,
      _onSpans([to, from], CallDirect(moveBytes, arguments)),
    ));
    if (op.reference) _add(CallDirect(rememberStore, [to]));
  }

  // The copy may be old while the elements it takes over are young.
  Null _extend(ValueId id, ExtendArray op) {
    final ExtendArray(:count, :length) = op;
    final scaled = !op.reference && op.bytes == 8;
    _definitions.add((
      id,
      CallDirect(
        op.reference ? extendReferences : extendBytes,
        [
          _number(op.classTag),
          op.source,
          scaled ? _add(MulI64(count, _number(8))) : count,
          scaled ? _wordBytes(length) : length,
        ],
        signature: const CallSignature(references: {1}, returnsReference: true),
        collects: true,
      ),
    ));
    if (op.reference) _add(remember(id));
  }

  // Scaling a length past the arena could wrap to a small request. The
  // allocator refuses the largest word like any length it cannot hold.
  ValueId _wordBytes(ValueId length) => _add(
    SelectI64(
      _add(UnsignedLessI64(length, _number(1 << 60))),
      _add(MulI64(length, _number(8))),
      _number(0x7fffffffffffffff),
    ),
  );

  /// The address of an element and the offset the access has to add. The
  /// collector finds the array through its own address, never this one.
  (ValueId, int) _word(ValueId array, ValueId index) {
    _add(RetainReference(array));
    final payload = _payloads[array];
    return (
      _add(SubProductI64(payload ?? array, index, _number(-8))),
      payload == null ? heapFormat.payload : 0,
    );
  }

  void _keepPayload(ValueId array) {
    if (_addressed.contains(array)) _payloads[array] = _payload(array);
  }

  WordOp _readElement(ReadElement op) {
    final (address, offset) = _word(op.array, op.index);
    return op.reference
        ? LoadReference(address, offset)
        : LoadWord(address, .word, offset);
  }

  Null _writeElement(ValueId id, WriteElement op) {
    final (address, offset) = _word(op.array, op.index);
    _definitions.add((id, StoreWord(address, op.value, .word, offset)));
    if (op.reference && _covered.add(op.array)) _remember(op.array, op.value);
  }
}

/// The arrays that keep the address of their first element: every new list
/// of bytes, and an array from outside a loop that accesses its elements.
Set<ValueId> _arraysToAddress(MirFunction body) {
  final arrays = <ValueId>{};
  var words = false;
  for (final block in body.blocks) {
    for (final (id, op) in block.definitions) {
      if (op is NewByteList) arrays.add(id);
      words |= op is ReadElement || op is WriteElement;
    }
  }
  if (!words) return arrays;
  final blocks = body.indexBlocks();
  for (final loop in Dominators(body.blocks).loops.values) {
    final own = {
      for (final id in loop) ...[
        ...blocks[id]!.parameters,
        for (final (value, _) in blocks[id]!.definitions) value,
      ],
    };
    for (final id in loop) {
      for (final (_, op) in blocks[id]!.definitions) {
        if (op case ReadElement(:final array) || WriteElement(:final array)
            when !own.contains(array)) {
          arrays.add(array);
        }
      }
    }
  }
  return arrays;
}
