part of '../dartc_lowering.dart';

/// Up to here, loads and stores take no more code than a call.
const _inlineBytes = 32;

/// Every target reaches less than this from an address in one instruction.
const _farOffset = 256;

/// The naturally aligned parts of [bytes] bytes, the widest first.
Iterable<(AccessWidth, int)> _pieces(int bytes) sync* {
  var at = 0;
  for (final width in AccessWidth.values.reversed) {
    for (; at + width.bytes <= bytes; at += width.bytes) {
      yield (width, at);
    }
  }
}

extension on _Lowering {
  WordOp? _span(SpanOp op) => switch (op) {
    PayloadOf(:final object) => _offsetOf(object, heapFormat.payload),
    FinishText(:final text) => CopyI64(text),
    ReadSpan() => _readSpan(op),
    WriteSpan() => _writeSpan(op),
    CopySpan(:final owner, :final sourceOwner)
        when (_bounds.literal(op.count) ?? _inlineBytes + 1) <= _inlineBytes =>
      _copyInline(op, [owner, sourceOwner]),
    CopySpan(:final owner, :final sourceOwner) => _onSpans([
      owner,
      sourceOwner,
    ], CallDirect(moveBytes, [op.to, op.from, op.count])),
    FillSpan(:final owner) => _onSpans([
      owner,
    ], CallDirect(fillBytes, [op.to, op.value, op.count])),
  };

  WordOp _offsetOf(ValueId object, int bytes) => AddI64(object, _number(bytes));

  AccessWidth _widthOf(int bytes) =>
      AccessWidth.values.firstWhere((width) => width.bytes == bytes);

  // The address may be all that is left of an object otherwise. What is the
  // same for each access goes into its offset.
  (ValueId, int) _spanPlace(
    ValueId owner,
    ValueId address,
    ValueId index,
    int scale,
  ) {
    _add(RetainReference(owner));
    final (base, start) = switch (_sources[address]) {
      PayloadOf(:final object) => (object, heapFormat.payload),
      IntAdd(:final left, :final right) when _bounds.literal(right) != null => (
        left,
        _bounds.literal(right)!,
      ),
      _ => (address, 0),
    };
    final (from, count) = _distance(index);
    final at = start + count * scale, isNear = at >= 0 && at < _farOffset;
    if (isNear && from == null) return (base, at);
    final (to, by, offset) = isNear ? (base, from!, at) : (address, index, 0);
    final place = _add(
      scale == 1 ? AddI64(to, by) : SubProductI64(to, by, _number(-scale)),
    );
    return (place, offset);
  }

  WordOp _writeSpan(WriteSpan op) {
    final (base, at) = _spanPlace(op.owner, op.address, op.index, op.scale);
    return op.bytes == laneBytes
        ? StoreLanes(base, op.value, at)
        : StoreWord(base, op.value, _widthOf(op.bytes), at);
  }

  WordOp _readSpan(ReadSpan op) {
    final ReadSpan(:bytes, :signed) = op;
    final (base, at) = _spanPlace(op.owner, op.address, op.index, op.scale);
    if (bytes == laneBytes) return LoadLanes(base, at);
    final load = LoadWord(base, _widthOf(bytes), at);
    if (!signed || bytes == 8) return load;
    if (bytes == 4) return SignExtendI32(_add(load));
    final free = 64 - 8 * bytes;
    final high = _add(ShiftLeftI64(_add(load), _number(free)));
    return ShiftRightI64(high, free, signed: true);
  }

  /// Reads everything before it writes, as the two can overlap.
  Null _copyInline(CopySpan op, List<ValueId> owners) {
    _copyNative(op.to, 0, op.from, _bounds.literal(op.count)!);
    owners.map(RetainReference.new).forEach(_add);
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
