part of '../dartc_optimize.dart';

/// Makes one test of two in a row that lead to the same place unless a number
/// is in a range. From the first number of the range on, only those in it are
/// below its length as words without a sign.
MirFunction _joinBounds(MirFunction body) {
  final bounds = _Bounds(body), joined = <BlockId, BasicBlock<MirOp>>{};
  for (final block in body.blocks.reversed) {
    if (block.end case Branch(:final yes, :final no)) {
      for (final (inner, out) in [(yes, no), (no, yes)]) {
        if (joined.containsKey(inner.block)) continue;
        if (bounds.join(block, inner, out) case final made?) {
          joined[block.id] = made;
          break;
        }
      }
    }
  }
  if (joined.isEmpty) return body;
  return body.withBlocks(
    pruneScalars(_reachable([for (final b in body.blocks) joined[b.id] ?? b])),
  );
}

/// The number `of` is below `at` plus `more` if that is `above` it, or else at
/// least that.
typedef _Side = ({ValueId of, bool above, ValueId at, int more});

final class _Bounds(final MirFunction _body) {
  late final _graph = _LoopGraph(_body), _ranges = _Ranges(_body);
  late var _next = _body.valueLimit;

  /// [block] with the test of [inner] too, where it goes unless to [out].
  BasicBlock<MirOp>? join(BasicBlock<MirOp> block, Edge inner, Edge out) {
    final Branch(:condition, :yes) = block.end as Branch;
    final second = _graph.blocks[inner.block]!, end = second.end;
    if (end is! Branch ||
        _graph.incoming.count(second.id) != 1 ||
        second.parameters.isNotEmpty) {
      return null;
    }
    final holds = _isSame(end.no, out);
    if (!holds && !_isSame(end.yes, out)) return null;
    final a = _sideOf(condition, inner == yes);
    final b = _sideOf(end.condition, holds);
    if (a == null || b == null || a.of != b.of || a.above == b.above) {
      return null;
    }
    // Others know a loop by the tests of the number that it counts.
    if (block.parameters.contains(a.of) &&
        _body.dominators.loops.containsKey(block.id)) {
      return null;
    }
    if (!second.definitions.every((d) => _measures(d, end.condition))) {
      return null;
    }
    final low = a.above ? b : a, high = a.above ? a : b;
    final first = _literal(low.at), last = _literal(high.at);
    if (first == null) return null;
    final from = first + low.more;
    final definitions = [...block.definitions, ...second.definitions];
    ValueId define(MirOp op) {
      definitions.add((ValueId(_next), op));
      return ValueId(_next++);
    }

    var of = a.of, length = high.at;
    if (last != null) {
      final count = last + high.more - from;
      if (count <= 0) return null;
      if (from != 0) of = define(IntAdd(of, define(IntLiteral(-from))));
      length = define(IntLiteral(count));
    } else if (from != 0 || !_ranges._natural(length, _Point(block.id, .end))) {
      // What the first test says of the length does not hold for the new one.
      return null;
    }
    return block.changed(
      definitions: definitions,
      end: Branch(define(IntBelow(of, length)), holds ? end.yes : end.no, out),
    );
  }

  /// Whether nothing is lost if the value [d] is there before its block is
  /// reached, which ends with a test of [condition].
  bool _measures((ValueId, MirOp) d, ValueId condition) => switch (d.$2) {
    IntLiteral() || IntAdd() || ElementCount() || StringLength() => true,
    IntLess() || WordEquals() =>
      d.$1 == condition ||
          (_graph.ops[condition]?.inputs.contains(d.$1) ?? false),
    _ => false,
  };

  int? _literal(ValueId v) => switch (_graph.ops[v]) {
    IntLiteral(:final value) when value.abs() < _longest => value,
    _ => null,
  };

  /// What it says of a number that [condition] [holds], or that it does not.
  _Side? _sideOf(ValueId condition, bool holds) {
    switch (_graph.ops[condition]) {
      case WordEquals(:final left, :final right)
          when _literalIs(_graph.ops[right], 0):
        return _sideOf(left, !holds);
      case IntLess(:final left, :final right):
        return _literal(left) == null
            ? (of: left, above: holds, at: right, more: 0)
            : (of: right, above: !holds, at: left, more: 1);
      default:
        return null;
    }
  }
}
