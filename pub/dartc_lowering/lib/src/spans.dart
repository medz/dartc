part of '../dartc_lowering.dart';

/// Up to here, loads and stores take no more code than a call.
const _inlineBytes = 32;

/// Whether every target reaches [bytes] bytes [offset] bytes from an address in
/// one instruction. AArch64 counts up to 4095 of them, or has nine signed bits.
bool _isNear(int offset, int bytes) =>
    offset >= -256 &&
    (offset < 256 || offset % bytes == 0 && offset < 4096 * bytes);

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
    ReadShared(:final address, :final bytes) => AcquireWord(
      address,
      _widthOf(bytes),
    ),
    WriteShared(:final address, :final value, :final bytes) => ReleaseWord(
      address,
      value,
      _widthOf(bytes),
    ),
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

  /// The value that [address] lies a number of bytes from, and that number.
  (ValueId, int) _apart(ValueId address) {
    var base = address, bytes = 0;
    while (true) {
      switch (_sources[base]) {
        case PayloadOf(:final object):
          return (object, bytes + heapFormat.payload);
        case IntAdd(:final left, :final right)
            when _sources[right] is IntLiteral:
          bytes += _knownNumber(right)!;
          base = left;
        case IntSubtract(:final left, :final right)
            when _sources[right] is IntLiteral:
          bytes -= _knownNumber(right)!;
          base = left;
        default:
          return (base, bytes);
      }
    }
  }

  WordOp _offsetOf(ValueId object, int bytes) => AddI64(object, _number(bytes));

  AccessWidth _widthOf(int bytes) =>
      AccessWidth.values.firstWhere((width) => width.bytes == bytes);

  /// The address of [bytes] bytes and the offset the access has to add. What is
  /// the same for each access goes into the offset, and those apart by a number
  /// share one address until the next call. The address may be all that is left
  /// of an object otherwise.
  (ValueId, int) _spanPlace(
    ValueId owner,
    ValueId address,
    ValueId index,
    int scale,
    int bytes,
  ) {
    _add(RetainReference(owner));
    var (base, start) = _apart(address);
    if (!_isNear(start, bytes)) {
      final (known, far) = _far[base] ??= (address, start);
      final isNear = _isNear(start - far, bytes);
      (base, start) = isNear ? (known, start - far) : (address, 0);
    }
    // A sum for this access alone can leave out what the offset adds. Without
    // an offset it would be all of the address.
    if (_sources[base] case IntAdd(:final left, :final right)
        when start != 0 &&
            function.usesOf(base) == 1 &&
            function.usesOf(address) == 1) {
      final (of, more) = _apart(left);
      if (more != 0 && _isNear(start + more, bytes)) {
        (base, start) = (_add(AddI64(of, right)), start + more);
      }
    }
    final (from, count) = _distance(index);
    final at = start + count * scale, isNear = _isNear(at, bytes);
    if (isNear && from == null) return (base, at);
    final (to, by, offset) = isNear ? (base, from!, at) : (address, index, 0);
    final place = (_elements[to] ??= {})[(by, scale)] ??= () {
      final (of, size) = _scaled(by, scale);
      return _add(
        size == 1 ? AddI64(to, of) : SubProductI64(to, of, _number(-size)),
      );
    }();
    return (place, offset);
  }

  WordOp _writeSpan(WriteSpan op) {
    final WriteSpan(:owner, :address, :index, :scale, :bytes) = op;
    final (base, at) = _spanPlace(owner, address, index, scale, bytes);
    return bytes == laneBytes
        ? StoreLanes(base, op.value, at)
        : StoreWord(base, op.value, _widthOf(bytes), at);
  }

  WordOp _readSpan(ReadSpan op) {
    final ReadSpan(:owner, :address, :index, :scale, :bytes, :signed) = op;
    final (base, at) = _spanPlace(owner, address, index, scale, bytes);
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
