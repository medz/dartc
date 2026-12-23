part of 'widen.dart';

/// A sum of values from outside a loop, a multiple of its counter and a
/// number.
final class _Linear(
  final Map<ValueId, int> terms,
  final int steps,
  final int number,
) {
  _Linear plus(_Linear other, [int factor = 1]) => _Linear(
    {
      for (final v in {...terms.keys, ...other.terms.keys})
        if ((terms[v] ?? 0) + factor * (other.terms[v] ?? 0) case final n
            when n != 0)
          v: n,
    },
    steps + factor * other.steps,
    number + factor * other.number,
  );

  bool get isNumber => terms.isEmpty && steps == 0;
  bool get isZero => isNumber && number == 0;
}

/// What a trip adds to a value that the loop carries, by an operation that
/// gives the same in any order.
typedef _Sum = ({ValueId parameter, ValueId next, WordOp op, ValueId added});

/// A loop whose trips all take the same way through its [body] and count one
/// up, and what every trip tests.
final class _Loop._(
  final BasicBlock<WordOp> before,
  final Edge entry,
  final BasicBlock<WordOp> header,
  final List<BasicBlock<WordOp>> body,
  final ValueTable<WordOp> _ops,
) {
  /// What the loop defines.
  final _homes = <ValueId>{};
  final _linear = <ValueId, _Linear?>{};
  late final ValueId counter;

  /// What the counter has to be below, and other conditions with whether
  /// they have to hold.
  final limits = <ValueId>{};
  final conditions = <(ValueId, bool)>[];
  final sums = <_Sum>[];

  /// What each parameter is before the first trip.
  late final entered = Map.fromIterables(header.parameters, entry.arguments);

  static _Loop? at(LirFunction f, BlockId id, Set<BlockId> inside) {
    final blocks = f.blockTable;
    final entries = f.incoming[id]!.where((b) => !inside.contains(b.id));
    final before = entries.singleOrNull;
    if (before == null || before.end is! Jump) return null;
    final way = <BasicBlock<WordOp>>[];
    Edge? next = Edge(id);
    do {
      final b = blocks[next!.block]!;
      if (way.contains(b) || way.isNotEmpty && b.parameters.isNotEmpty) {
        return null;
      }
      way.add(b);
      next = b.end.edges.where((e) => inside.contains(e.block)).singleOrNull;
      if (next == null) return null;
    } while (next.block != id);
    if (way.length != inside.length) return null;
    final entry = before.end.edges.single;
    final loop = _Loop._(before, entry, blocks[id]!, way, f.operations);
    return loop._counts(next.arguments) && loop._tests() ? loop : null;
  }

  bool _counts(List<ValueId> back) {
    for (final b in body) {
      _homes
        ..addAll(b.parameters)
        ..addAll(b.definitions.map((d) => d.$1));
    }
    final counters = <(ValueId, ValueId)>[];
    for (final (i, p) in header.parameters.indexed) {
      if (_sumOf(p, back[i]) case final sum?) {
        sums.add(sum);
      } else {
        counters.add((p, back[i]));
      }
    }
    if (counters.length != 1) return false;
    final (first, next) = counters.single;
    counter = first;
    final step = linear(next);
    return step != null &&
        step.terms.isEmpty &&
        step.steps == 1 &&
        step.number == 1;
  }

  /// How [next] adds to [parameter], if nothing else in the loop reads either.
  /// What it adds is no number, as that is what a counter does.
  _Sum? _sumOf(ValueId parameter, ValueId next) {
    final op = _ops[next];
    final (left, right) = switch (op) {
      AddI64(:final left, :final right) ||
      AndI64(:final left, :final right) ||
      OrI64(:final left, :final right) ||
      XorI64(:final left, :final right) => (left, right),
      _ => (null, null),
    };
    if (left != parameter && right != parameter) return null;
    final added = left == parameter ? right! : left!;
    if (_isFixed(added) || _reads(parameter) != 1 || _reads(next) != 1) {
      return null;
    }
    return (parameter: parameter, next: next, op: op!, added: added);
  }

  /// How often the trips read [v].
  int _reads(ValueId v) => [
    for (final b in body) ...[
      for (final (_, op) in b.definitions) ...op.inputs,
      if (b.end case Branch(:final condition)) condition,
      for (final edge in b.end.edges)
        if (!_leaves(edge)) ...edge.arguments,
    ],
  ].where((read) => read == v).length;

  bool _tests() {
    for (final b in body) {
      final end = b.end;
      if (end is Jump) continue;
      if (end is! Branch) return false;
      final holds = !_leaves(end.yes);
      final condition = _ops[end.condition];
      if (_isFixed(end.condition)) {
        conditions.add((end.condition, holds));
        continue;
      }
      if (condition is! CompareI64) return false;
      final CompareI64(:left, :right) = condition;
      if (_isFixed(left) && _isFixed(right)) {
        conditions.add((end.condition, holds));
        continue;
      }
      final index = linear(left);
      if (condition is EqualI64 ||
          !holds ||
          !_isFixed(right) ||
          index == null ||
          index.terms.isNotEmpty ||
          index.steps != 1 ||
          index.number < 0 ||
          index.number > 1) {
        return false;
      }
      limits.add(right);
    }
    return limits.isNotEmpty;
  }

  bool _leaves(Edge edge) => !body.any((b) => b.id == edge.block);

  /// Whether [v] is a number or from outside the loop.
  bool _isFixed(ValueId v) => !_homes.contains(v) || _ops[v] is ConstI64;

  WordOp? operator [](ValueId v) => _ops[v];

  bool isInside(ValueId v) => _homes.contains(v);

  /// How [v] follows from the counter, or null if it does not by sums alone.
  _Linear? linear(ValueId v) => _linear.putIfAbsent(v, () {
    if (v == counter) return _Linear(const {}, 1, 0);
    if (!_isFixed(v) || _ops[v] is ConstI64) return _inLoop(v);
    return _Linear({v: 1}, 0, 0);
  });

  _Linear? _inLoop(ValueId v) {
    switch (_ops[v]) {
      case ConstI64(:final bits):
        return _Linear(const {}, 0, bits);
      case AddI64(:final left, :final right):
        return _sum(left, right, 1);
      case SubI64(:final left, :final right):
        return _sum(left, right, -1);
      case MulI64(:final left, :final right) when _number(right) != null:
        return _sum(null, left, _number(right)!);
      case ShiftLeftI64(:final left, :final right) when _number(right) != null:
        return _sum(null, left, 1 << (_number(right)! & 63));
      case SubProductI64(:final from, :final left, :final right)
          when _number(right) != null:
        return _sum(from, left, -_number(right)!);
      default:
        return null;
    }
  }

  int? _number(ValueId v) => switch (_ops[v]) {
    ConstI64(:final bits) => bits,
    _ => null,
  };

  _Linear? _sum(ValueId? base, ValueId other, int factor) {
    final from = base == null ? _Linear(const {}, 0, 0) : linear(base);
    final by = linear(other);
    return from == null || by == null ? null : from.plus(by, factor);
  }
}
