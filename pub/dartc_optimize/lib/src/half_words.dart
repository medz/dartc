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
        return _WithNumber(x, n, IntRotateRight32.new);
      }
    }
    return null;
  }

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
