part of '../dartc_optimize.dart';

/// Dart compares ints with their signs. The carry of a sum and other
/// comparisons of whole words take a detour: the lowest number turns the order
/// of all words into that of numbers without signs, or the highest bit of a
/// term follows from those of the words.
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

  /// The highest bit of [word], if that follows from the bits of two words and
  /// of their sum as the carry of the sum does, or from those of their
  /// difference as what it borrows does.
  ///
  /// The bits of the three can have any values, as another carry comes from
  /// below. So the eight cases tell whether two terms always agree, however
  /// they are written.
  _Simpler? _carriedOut(ValueId word) {
    for (final v in _leavesOf(word)) {
      final (a, b, isSum) = switch (_ops[v]) {
        IntAdd(:final left, :final right) => (left, right, true),
        IntSubtract(:final left, :final right) => (left, right, false),
        _ => (v, v, false),
      };
      if (a == b) continue;
      final table = _table(word, {a: 0xf0, b: 0xcc, v: 0xaa});
      if (isSum && table == 0xd4) return _WithValue(v, a, IntCarry.new);
      if (!isSum && table == 0x8e) return _WithValue(a, b, IntCarry.new);
    }
    return null;
  }

  /// What [word] computes from bit by bit, if that is little.
  List<ValueId> _leavesOf(ValueId word) {
    final leaves = <ValueId>[], open = [word];
    while (open.isNotEmpty && leaves.length < 8) {
      final v = open.removeLast();
      switch (_ops[v]) {
        case IntAnd(:final left, :final right) ||
            IntOr(:final left, :final right) ||
            IntXor(:final left, :final right):
          open
            ..add(right)
            ..add(left);
        default:
          leaves.add(v);
      }
    }
    return open.isEmpty ? leaves : const [];
  }

  /// The bit of [v] for each of the eight cases that the [inputs] tell, or null
  /// if it needs something else.
  int? _table(ValueId v, Map<ValueId, int> inputs) {
    if (inputs[v] case final known?) return known;
    if (_literal(v) case final n?) return n < 0 ? 0xff : 0;
    int? both(ValueId x, ValueId y, int Function(int, int) join) =>
        switch ((_table(x, inputs), _table(y, inputs))) {
          (final x?, final y?) => join(x, y),
          _ => null,
        };
    return switch (_ops[v]) {
      IntAnd(:final left, :final right) => both(left, right, (x, y) => x & y),
      IntOr(:final left, :final right) => both(left, right, (x, y) => x | y),
      IntXor(:final left, :final right) => both(left, right, (x, y) => x ^ y),
      _ => null,
    };
  }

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
