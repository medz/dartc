part of '../dartc_optimize.dart';

/// The mask that keeps the low half of a word.
const _low = 0xffffffff;

extension on _Numbers {
  /// The rotation of a word of 32 bits that [join] makes from two shifts, such
  /// as `x >>> 7 | x << 25 & 0xffffffff`. The mask can also be on all of it. The
  /// high half of `x` is zero, or the first shift would move it down.
  _Simpler? _rotated(MirOp? join, {required bool masked}) {
    if (join is! IntOr) return null;
    var low = join.left, high = join.right;
    if (_ops[low] is! IntShiftRight) (low, high) = (high, low);
    final up = _unmasked(high);
    if ((_ops[low], _ops[up])
        case (
          IntShiftRight(left: final word, right: final count),
          IntShiftLeft(left: final same, right: final rest),
        )
        when masked || up != high) {
      final x = _unmasked(word), n = _literal(count) ?? 0;
      if (n > 0 &&
          n < 32 &&
          _literal(rest) == 32 - n &&
          _unmasked(same) == x &&
          _isLow(word, {})) {
        return _Other(IntRotateRight32(x, count));
      }
    }
    return null;
  }

  /// The shift to the right that fills with zeros, for one of which [mask]
  /// takes just the bits that were there.
  _Simpler? _unsigned(MirOp? shift, int mask) {
    if (shift is! IntShiftRight) return null;
    final IntShiftRight(:left, :right) = shift;
    final n = _literal(right) ?? 0;
    return n > 0 && n < 64 && mask == -1 >>> n
        ? _Other(IntShiftRight(left, right, signed: false))
        : null;
  }

  _Simpler? _unsignedLanes(MirOp? shift, MirOp? mask) {
    if (shift is! ShiftedLanes || mask is! JoinedHalves) return null;
    final ShiftedLanes(:lanes, :count) = shift;
    final n = _literal(count) ?? 0, lane = _low >> n, half = lane << 32 | lane;
    return shift.shift != .left &&
            n > 0 &&
            _literal(mask.left) == half &&
            _literal(mask.right) == half
        ? _Other(ShiftedLanes(.right, lanes, count))
        : null;
  }

  /// The half at [index] of what [op] rounds to singles, if all of it was
  /// singles before.
  _Simpler? _halfOfSingles(SinglesOf op, int index) {
    if (index == 1) return _number(0);
    final doubles = _ops[op.doubles];
    if (doubles is! JoinedHalves) return null;
    final lower = _ops[doubles.left], upper = _ops[doubles.right];
    if (lower is! SingleToDouble || upper is! SingleToDouble) return null;
    final high = _made(IntShiftLeft(upper.value, _added(32)));
    return _Other(IntOr(_low32(lower.value), high));
  }

  /// The low half of [v] before zeros.
  ValueId _low32(ValueId v) =>
      _isLow(v, {}) ? v : _made(IntAnd(v, _added(_low)));

  ValueId _unmasked(ValueId v) => switch (_ops[v]) {
    IntAnd(:final left, :final right) when _literal(right) == _low => left,
    IntAnd(:final left, :final right) when _literal(left) == _low => right,
    _ => v,
  };

  /// Whether the high half of [v] is zero, if that of each in [assumed] is. A
  /// parameter holds what its edges give, where a loop assumes what it shows. No
  /// edge leads to the entry, whose parameters callers give.
  bool _isLow(ValueId v, Set<ValueId> assumed) =>
      !assumed.add(v) ||
      switch (_graph.ops[v]) {
        IntLiteral(:final value) => value.toUnsigned(32) == value,
        IntAnd(right: final v) ||
        IntShiftRight(left: final v) => _isLow(v, assumed),
        IntOr(:final left, :final right) || IntXor(:final left, :final right) =>
          _isLow(left, assumed) && _isLow(right, assumed),
        ReadSpan(:final bytes, :final signed) => bytes <= 4 && !signed,
        IntRotateRight32() => true,
        null => _graph.arguments[v]?.every((v) => _isLow(v, assumed)) ?? false,
        _ => false,
      };
}
