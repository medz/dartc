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
  /// difference as what it borrows does. A carry from an earlier sum can be
  /// added or taken too.
  ///
  /// The bits of the three can have any values, as another carry comes from
  /// below. So the eight cases tell whether two terms always agree, however
  /// they are written.
  _Simpler? _carriedOut(ValueId word) {
    final parts = [word];
    for (var i = 0; i < parts.length; i++) {
      if (_ops[parts[i]] case final BinaryWord op when _isBitwise(op)) {
        if (i > 15) return null;
        parts
          ..add(op.left)
          ..add(op.right);
      }
    }
    for (final v in parts) {
      final op = _ops[v];
      if (op is! IntAdd && op is! IntSubtract) continue;
      final BinaryWord(:left, :right) = op as BinaryWord;
      final cases = op is IntAdd ? 0xd4 : 0x8e;
      bool follows(ValueId a, ValueId b) =>
          a != b && _table(word, a, b, v) == cases;
      // What a sum or difference of [x] in [v] tells.
      IntCarry carry(ValueId v, ValueId x, ValueId y) =>
          op is IntAdd ? IntCarry(v, x) : IntCarry(x, y);
      if (follows(left, right)) {
        final IntCarry(left: x, right: y) = carry(v, left, right);
        return _WithValue(x, y, IntCarry.new);
      }
      for (final (inner, last) in [
        (left, right),
        if (op is IntAdd) (right, left),
      ]) {
        final first = _ops[inner];
        if (first is! BinaryWord || first.runtimeType != op.runtimeType) {
          continue;
        }
        final BinaryWord(left: x, right: y) = first;
        if (_isCarry(last) && follows(x, y) ||
            _isCarry(y) && follows(x, last) ||
            op is IntAdd && _isCarry(x) && follows(y, last)) {
          return _WithBoth(carry(inner, x, y), carry(v, inner, last));
        }
      }
    }
    return null;
  }

  static bool _isBitwise(MirOp? op) =>
      op is IntAnd || op is IntOr || op is IntXor;

  /// The bit of [v] in each of the eight cases for [a], [b] and [sum], or null
  /// if it needs something else.
  int? _table(ValueId v, ValueId a, ValueId b, ValueId sum) {
    if (v == sum) return 0xaa;
    if (v == a) return 0xf0;
    if (v == b) return 0xcc;
    if (_literal(v) case final n?) return n < 0 ? 0xff : 0;
    final op = _ops[v];
    if (op is! BinaryWord || !_isBitwise(op)) return null;
    final x = _table(op.left, a, b, sum), y = _table(op.right, a, b, sum);
    return x == null || y == null ? null : _Numbers._computed(op, x, y);
  }

  /// Whether [v] is zero or one, as what the last trip of a loop carried is.
  bool _isCarry(ValueId v) => (_graph.arguments[v] ?? [v]).every(
    (v) => switch (_made(v)) {
      IntLiteral(:final value) => value == 0 || value == 1,
      IntShiftRight(:final right, signed: false) => switch (_made(right)) {
        IntLiteral(value: 63) => true,
        _ => false,
      },
      final op => _Numbers._isBit(op),
    },
  );

  MirOp? _made(ValueId v) => _ops[v] ?? _graph.ops[v];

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
