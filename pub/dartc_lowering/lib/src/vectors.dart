part of '../dartc_lowering.dart';

extension on _Lowering {
  WordOp _lanes(LanesOp op) => switch (op) {
    HalfOf(:final lanes, :final index) => LaneWord(
      lanes,
      index,
      floating: true,
    ),
    LanesRoot(:final lanes, :final width) => RootLanes(lanes, width),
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
    _ => JoinWords(low, high),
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
