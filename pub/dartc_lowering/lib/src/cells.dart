part of '../dartc_lowering.dart';

extension on _Lowering {
  WordOp _cell(CellOp op) => switch (op) {
    NewCells(:final count, :final live) => _cells(count, live),
    ReadCell(:final area, :final slot) => LoadWord(area, .word, 8 * slot),
    WriteCell(:final area, :final slot, :final value) => StoreWord(
      area,
      value,
      .word,
      8 * slot,
    ),
    ReadBinding(:final word) => LoadWord(
      _bindingAddress(),
      .word,
      bindings[word]!,
    ),
    WriteBinding(:final word, :final value) => StoreWord(
      _bindingAddress(),
      value,
      .word,
      bindings[word]!,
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
      StaticCall(:final signature) => [
        record,
        for (var i = 1; i < signature.recordResult; i++) _fresh(),
      ],
      _ => [
        for (
          var i = 0;
          i <
              function.signature.recordParameters[function.parameters.indexOf(
                record,
              )]!;
          i++
        )
          _fresh(),
      ],
    },
  );

  /// The [values] a call or the entry passes, with records as their fields.
  List<ValueId> _spread(List<ValueId> values, CallSignature signature) => [
    for (final (i, value) in values.indexed)
      if (signature.recordParameters.containsKey(i))
        ..._fields(value)
      else
        value,
  ];
}

/// The signature that passes each field of a record on its own.
CallSignature _laneSignature(CallSignature signature) {
  if (!signature.carriesRecords) return signature;
  int at(int parameter) {
    var lane = parameter;
    for (final MapEntry(key: i, value: width)
        in signature.recordParameters.entries) {
      if (i < parameter) lane += width - 1;
    }
    return lane;
  }

  return CallSignature(
    doubles: {for (final i in signature.doubles) at(i)},
    returnsDouble: signature.returnsDouble,
    recordParameters: signature.recordParameters,
    references: {for (final i in signature.references) at(i)},
    returnsReference: signature.returnsReference,
    resultBanks: List.filled(signature.recordResult, false),
  );
}
