part of '../dartc_optimize.dart';

/// Dart compares ints with their signs. What needs the order of words without
/// signs, such as the carry of a sum, takes a detour: the lowest number turns
/// one order into the other.
extension on _Numbers {
  /// What `x ^ lowest < y ^ lowest` compares, or the same with sums.
  _Simpler? _withoutSigns(IntLess op) {
    final left = _turned(op.left);
    if (left == null) return null;
    if (_literal(op.right) case final n?) {
      return _WithNumber(left, n ^ _lowest, IntCarry.new);
    }
    final right = _turned(op.right);
    return right == null ? null : _WithValue(left, right, IntCarry.new);
  }

  /// The word that [v] is with another highest bit, which adding the lowest
  /// number changes too.
  ValueId? _turned(ValueId v) => switch (_ops[v]) {
    IntXor(:final left, :final right) ||
    IntAdd(:final left, :final right) ||
    IntSubtract(
      :final left,
      :final right,
    ) when _literal(right) == _lowest => left,
    IntXor(:final left, :final right) ||
    IntAdd(:final left, :final right) when _literal(left) == _lowest => right,
    _ => null,
  };

  static const _lowest = -0x8000000000000000;
}

/// The jump that takes the place of [end] if both ways lead to one block and
/// differ only in what a test is as a number: in one where it holds and zero
/// where not or, for the carry of a sum, in a word with that added. The sums get
/// numbers from [next] on.
(Jump, List<(ValueId, MirOp)>)? _counted(
  Transfer end,
  ValueTable<MirOp> ops,
  int next,
) {
  if (end is! Branch || end.yes.block != end.no.block) return null;
  final Branch(:condition, :yes, :no) = end;
  final test = ops[condition];
  if (!_Numbers._isBit(test)) return null;
  final arguments = <ValueId>[], sums = <(ValueId, MirOp)>[];
  for (final (i, a) in yes.arguments.indexed) {
    final b = no.arguments[i];
    if (a == b) {
      arguments.add(a);
    } else if (_literalIs(ops[a], 1) && _literalIs(ops[b], 0)) {
      arguments.add(condition);
    } else if ((test, ops[a])
        case (IntCarry(), IntAdd(:final left, :final right))
        when left == b && _literalIs(ops[right], 1)) {
      final sum = ValueId(next + sums.length);
      sums.add((sum, IntAdd(b, condition)));
      arguments.add(sum);
    } else {
      return null;
    }
  }
  return (Jump(Edge(yes.block, arguments)), sums);
}
