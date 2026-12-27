part of '../dartc_lowering.dart';

extension on _Lowering {
  WordOp _cell(CellOp op) => switch (op) {
    NewCells(:final count) => StackSpace(8 * max(count, 1)),
    ReadCell(:final area, :final slot) => LoadWord(area, .word, 8 * slot),
    WriteCell(:final area, :final slot, :final value) => StoreWord(
      area,
      value,
      .word,
      8 * slot,
    ),
    ReadBinding(:final word) =>
      word.traced
          ? LoadReference(_bindingAddress(), bindings[word]!)
          : LoadWord(_bindingAddress(), .word, bindings[word]!),
    WriteBinding(:final word, :final value, :final isUpper) => _storeHalf(
      _bindingAddress(),
      value,
      bindings[word]!,
      isUpper: isUpper,
    ),
  };

  WordOp? _record(RecordOp op) => switch (op) {
    ConstructRecord() => null,
    ProjectRecord(:final record, :final index) => CopyI64(
      _fields(record)[index],
    ),
  };

  /// A record is the values of its fields everywhere. A use can come before
  /// the definition in the order of the blocks.
  List<ValueId> _fields(ValueId record) => _records.putIfAbsent(
    record,
    () => switch (_sources[record]) {
      ConstructRecord(:final fields) => fields,
      StaticCall(:final signature) || Invoke(:final signature) => [
        record,
        for (var i = 1; i < signature.resultLanes.length; i++) _fresh(),
      ],
      _ => throw StateError('A record needs a construction or a call.'),
    },
  );
}
