part of '../dartc_lowering.dart';

extension on _Lowering {
  WordOp? _span(ValueId id, SpanOp op) => switch (op) {
    PayloadOf(:final object) => _offsetOf(object, heapFormat.payload),
    FinishText(:final text) => CopyI64(text),
    ReadSpan() => _readSpan(op),
    WriteSpan(:final owner, :final value, :final bytes) => StoreWord(
      _spanAddress(owner, op.address, op.index, op.scale),
      value,
      _widthOf(bytes),
    ),
    CopySpan(:final owner, :final sourceOwner) => _onSpans([
      owner,
      sourceOwner,
    ], CallDirect(moveBytes, [op.to, op.from, op.count])),
    FillSpan(:final owner) => _onSpans([
      owner,
    ], CallDirect(_fillBytes, [op.to, op.value, op.count])),
  };

  WordOp _offsetOf(ValueId object, int bytes) => AddI64(object, _number(bytes));

  AccessWidth _widthOf(int bytes) =>
      AccessWidth.values.firstWhere((width) => width.bytes == bytes);

  // The address may be all that is left of an object otherwise.
  ValueId _spanAddress(
    ValueId owner,
    ValueId address,
    ValueId index,
    int scale,
  ) {
    _add(RetainReference(owner));
    if (_bounds.literal(index) == 0) return address;
    return _add(
      scale == 1
          ? AddI64(address, index)
          : SubProductI64(address, index, _number(-scale)),
    );
  }

  WordOp _readSpan(ReadSpan op) {
    final ReadSpan(:bytes, :signed) = op;
    final load = LoadWord(
      _spanAddress(op.owner, op.address, op.index, op.scale),
      _widthOf(bytes),
    );
    if (!signed || bytes == 8) return load;
    if (bytes == 4) return SignExtendI32(_add(load));
    final free = 64 - 8 * bytes;
    final high = _add(ShiftLeftI64(_add(load), _number(free)));
    return ShiftRightI64(high, free, signed: true);
  }

  /// These functions collect nothing, so the owners need only live until
  /// the call.
  WordOp _onSpans(List<ValueId> owners, WordOp call) {
    for (final owner in owners) {
      _add(RetainReference(owner));
    }
    return call;
  }
}

const _fillBytes = (library: 'libc', name: 'memset');
