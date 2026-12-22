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
    ReadElement(:final array, :final index, reference: true) => LoadReference(
      _word(array, index),
      heapFormat.payload,
    ),
    ReadElement(:final array, :final index) => LoadWord(
      _word(array, index),
      .word,
      heapFormat.payload,
    ),
    WriteElement() => _writeElement(id, op),
  };

  // Scaling a length past the arena could wrap to a small request. The
  // allocator refuses the largest word like any length it cannot hold.
  ValueId _wordBytes(ValueId length) => _add(
    SelectI64(
      _add(UnsignedLessI64(length, _number(1 << 60))),
      _add(MulI64(length, _number(8))),
      _number(0x7fffffffffffffff),
    ),
  );

  // The access folds the header into its offset. The collector finds the
  // array through its own address, never through that of an element.
  ValueId _word(ValueId array, ValueId index) {
    _add(RetainReference(array));
    return _add(SubProductI64(array, index, _number(-8)));
  }

  Null _writeElement(ValueId id, WriteElement op) {
    _definitions.add((
      id,
      StoreWord(_word(op.array, op.index), op.value, .word, heapFormat.payload),
    ));
    if (op.reference && _covered.add(op.array)) _remember(op.array, op.value);
  }
}
