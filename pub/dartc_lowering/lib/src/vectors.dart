part of '../dartc_lowering.dart';

extension on _Lowering {
  WordOp _lanes(LanesOp op) => switch (op) {
    HalfOf(:final lanes, :final index) => LaneWord(
      lanes,
      index,
      floating: true,
    ),
    LanesRoot(:final lanes, :final width) => RootLanes(lanes, width),
    SignsOf(:final lanes, :final width) => LaneSigns(lanes, width),
    DoublesOf(:final singles, :final upper) => WidenLanes(
      singles,
      upper: upper,
    ),
    SinglesOf(:final doubles) => NarrowLanes(doubles),
    ShiftedLanes(:final shift, :final lanes, :final count) => ShiftLanes(
      shift,
      lanes,
      count,
    ),
    ChosenLanes(:final mask, :final yes, :final no) => SelectLanes(
      mask,
      yes,
      no,
    ),
    ShuffledLanes() => _shuffle(op),
  };

  /// Two halves that are one value repeat it.
  WordOp _ofHalves(ValueId low, ValueId high) => switch (_knownNumber(low)) {
    _ when low == high => switch (_repeated(low)) {
      final lane? => RepeatLane(lane, .word32),
      null => RepeatLane(low, .word, floating: true),
    },
    final n? when n == _knownNumber(high) => RepeatLane(low, .word),
    _ => _loadOf(low, high) ?? JoinWords(low, high),
  };

  /// What both halves of the word [v] are.
  ValueId? _repeated(ValueId v) => switch (_sources[v]) {
    IntOr(:final left, :final right) => switch (_sources[right]) {
      IntShiftLeft(left: final same, right: final count)
          when same == left && _bounds.literal(count) == 32 =>
        left,
      _ => null,
    },
    _ => null,
  };

  /// The value of which [low] and [high] are the halves.
  ValueId _whole(ValueId low, ValueId high) =>
      switch ((_sources[low], _sources[high])) {
        (HalfOf(:final lanes, index: 0), HalfOf(lanes: final other, index: 1))
            when lanes == other =>
          lanes,
        _ => _add(_ofHalves(low, high)),
      };

  /// Reads [low] and [high] at once if they are from words side by side that
  /// nothing has written since.
  WordOp? _loadOf(ValueId low, ValueId high) {
    if (_sources[low] is! ReadField && _sources[low] is! ReadBinding) {
      return null;
    }
    LoadWord? lower, upper;
    for (final (id, op) in _definitions.reversed) {
      if (op.effects.writes.isNotEmpty) return null;
      if (op is! LoadWord) continue;
      if (id == low) lower = op;
      if (id == high) upper = op;
      if (lower == null || upper == null) continue;
      return lower.address == upper.address && lower.offset + 8 == upper.offset
          ? LoadLanes(lower.address, lower.offset)
          : null;
    }
    return null;
  }

  /// Stores [value], with the word before it if that is its lower half.
  WordOp _storeHalf(
    ValueId address,
    ValueId value,
    int offset, {
    required bool isUpper,
  }) {
    var at = isUpper ? _definitions.length - 1 : -1;
    while (at >= 0 && _definitions[at].$2 is ComputeOp) {
      at--;
    }
    if (at >= 0) {
      if (_definitions[at].$2
          case StoreWord(
            address: final same,
            value: final lower,
            offset: final before,
          )
          when same == address && before == offset - 8) {
        _definitions.removeAt(at);
        return StoreLanes(address, _whole(lower, value), before);
      }
    }
    return StoreWord(address, value, .word, offset);
  }

  WordOp _shuffle(ShuffledLanes op) {
    final ShuffledLanes(:left, :right, :order) = op;
    if (_bounds.literal(order) case final n?) {
      return ShuffleLanes(left, right, n);
    }
    ValueId bit(int at) => _add(
      AndI64(at == 0 ? order : _add(ShiftRightI64(order, at)), _number(1)),
    );
    ValueId half(ValueId lanes, int from) {
      final low = _add(LaneWord(lanes, 0)), high = _add(LaneWord(lanes, 1));
      ValueId lane(int from) {
        final half = _add(SelectI64(bit(from + 1), high, low));
        final by = _add(ShiftLeftI64(bit(from), _number(5)));
        return _add(ShiftRightByI64(half, by, signed: false));
      }

      final first = _add(ZeroExtendI32(lane(from)));
      final second = _add(ShiftLeftI64(lane(from + 2), _number(32)));
      return _add(OrI64(first, second));
    }

    return JoinWords(half(left, 0), half(right, 4));
  }
}
