part of 'widen.dart';

/// How trips change a value that they carry, where any order gives the same.
enum _Fold() {
  add,
  and,
  or,
  xor,
  least,
  most;

  /// The bits of a word that this leaves as they are.
  int get none => this == and ? -1 : 0;

  /// Whether this picks one of the numbers it is given.
  bool get picks => this == least || this == most;

  LaneArithmetic get lanes => switch (this) {
    add => .add,
    and => .and,
    or => .or,
    xor => .xor,
    least || most => throw StateError('A pick is a choice: $this'),
  };
}

/// What the trips make of `parameter`: `next` at the end of each. Only `nodes`
/// lead there. Numbers are in order as words with a sign unless `unsigned`.
final class _Sum(
  final ValueId parameter,
  final ValueId next,
  final _Fold fold,
  final Set<ValueId> nodes, {
  final ValueId? pick,
  final bool unsigned = false,

  /// What a trip adds at most if it adds known numbers alone.
  final int? most,
}) {
  final parts = <_Part>[];
  List<_Lanes>? added;
  late bool signed;
}

extension on _Loop {
  /// How [next] follows from [parameter], if nothing else in the loop reads
  /// what leads there.
  _Sum? _sumOf(ValueId parameter, ValueId next) {
    final sum = _pick(parameter, next) ?? _path(parameter, next);
    if (sum == null) return null;
    bool own(ValueId v) => v == parameter || sum.nodes.contains(v);
    for (final (id, op) in definitions) {
      if (!sum.nodes.contains(id) && op.inputs.any(own)) return null;
    }
    for (final test in tests) {
      if (own(test.condition)) return null;
    }
    return _back.where(own).length == 1 ? sum : null;
  }

  /// A number that every trip adds is no sum, as that is what a counter does.
  _Sum? _path(ValueId parameter, ValueId next) {
    const no = -1, unknown = 1 << 32;
    // What the ways to each value add at most, unless none leads there.
    final most = <ValueId, int>{parameter: 0};
    _Fold? fold;
    var varies = false;
    int lead(ValueId v) {
      if (most[v] case final known?) return known;
      final op = this[v];
      var found = no;
      if (op case CopyI64(:final value)) found = lead(value);
      if (op case SelectI64(:final ifTrue, :final ifFalse)) {
        final a = lead(ifTrue), b = lead(ifFalse);
        if (a != no && b != no) found = a < b ? b : a;
        varies |= found != no;
      }
      if ((_foldOf(op), op?.inputs) case (final own?, [final a, final b])) {
        final (left, right) = (lead(a), lead(b));
        if ((left == no) != (right == no) && (fold ??= own) == own) {
          final (way, added) = left == no ? (right, a) : (left, b);
          varies |= !_isFixed(added);
          found = switch (this[added]) {
            ConstI64(:final bits) when bits >= 0 && bits < 256 => way + bits,
            _ => unknown,
          };
        }
      }
      return most[v] = found;
    }

    final all = lead(next);
    if (all == no || fold == null || !varies) return null;
    return _Sum(parameter, next, fold!, {
      for (final MapEntry(:key, :value) in most.entries)
        if (value != no && key != parameter) key,
    }, most: all < unknown ? all : null);
  }

  /// The less or the greater one of [parameter] and what a trip reads.
  _Sum? _pick(ValueId parameter, ValueId next) {
    if (this[next] is! SelectI64 && this[next] is! CopyI64) return null;
    final nodes = {next};
    WordOp? chosen(ValueId v) => switch (this[v]) {
      CopyI64(:final value) when nodes.add(value) => chosen(value),
      final op => op,
    };
    final op = chosen(next);
    if (op is! SelectI64) return null;
    final (condition, :holds) = test(op.condition);
    nodes.addAll([op.condition, condition]);
    final order = this[condition];
    if (order is! SignedLessI64 && order is! UnsignedLessI64) return null;
    final CompareI64(:left, :right) = order! as CompareI64;
    final (yes, no) = holds ? (op.ifTrue, op.ifFalse) : (op.ifFalse, op.ifTrue);
    final least = yes == left && no == right;
    if (!least && (yes != right || no != left) ||
        (left == parameter) == (right == parameter)) {
      return null;
    }
    return _Sum(
      parameter,
      next,
      least ? .least : .most,
      nodes,
      pick: left == parameter ? right : left,
      unsigned: order is UnsignedLessI64,
    );
  }
}

_Fold? _foldOf(WordOp? op) => switch (op) {
  AddI64() => .add,
  AndI64() => .and,
  OrI64() => .or,
  XorI64() => .xor,
  _ => null,
};
