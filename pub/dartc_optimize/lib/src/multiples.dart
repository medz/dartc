part of '../dartc_optimize.dart';

/// A row i marks the proper multiples of i. The rows before i have
/// already written every product i*j with 2 <= j < i, even if a marked
/// row was skipped. Row two also covers every product with an even factor.
/// Outside the fill, the traversal and all reads stay in source order.
MirFunction reduceProductWrites(MirFunction f) {
  final counted =
      f.blocks.any((b) => b.definitions.firstOrNull?.$2 is ScanBytes)
      ? countZeroSuffixes(f)
      : f;
  late final rows = _Rows(f);
  late final result = {for (final b in counted.blocks) b.id: b};
  late var next = counted.valueLimit;
  late var label = result.keys.fold(0, (n, k) => n > k.index ? n : k.index + 1);
  ValueId fresh() => ValueId(next++);
  final checks = <BlockId, BasicBlock<MirOp>>{};
  for (final b in f.blocks) {
    if (b.definitions case [(final mark, final FillBits op)]) {
      final guard = rows.guard(b, op);
      if (guard == null) continue;
      final branch = result[guard.id]!.end as Branch;
      final i = op.step;
      final big = fresh(), done = fresh(), square = fresh();
      final two = fresh(), first = fresh(), adjust = fresh(), step = fresh();
      final safe = BlockId(label++);
      // A larger square exceeds every legal length. Test before
      // multiplying so a wrapped product never becomes an index.
      result[guard.id] = BasicBlock(guard.id, guard.parameters, [
        (big, IntLiteral(0x7fffffff)),
        (done, IntLess(big, i)),
      ], Branch(done, branch.yes, Edge(safe)));
      checks[guard.id] = BasicBlock(safe, [], [
        (square, IntMultiply(i, i)),
        (branch.condition, IntLess(op.last, square)),
      ], branch);
      result[b.id] = BasicBlock(b.id, [], [
        (two, IntLiteral(2)),
        (first, WordEquals(i, two)),
        (adjust, IntAdd(first, first)),
        (step, IntSubtract(op.start, adjust)),
        (mark, FillBits(op.list, square, op.last, step, op.bit)),
      ], b.end);
    }
  }
  if (checks.isEmpty) return counted;
  return counted.withBlocks([
    for (final b in result.values) ...[b, ?checks[b.id]],
  ]);
}

final class _Rows(final MirFunction body) {
  late final incoming = _predecessors(body);
  late final blocks = {for (final b in body.blocks) b.id: b};
  late final ops = {
    for (final b in body.blocks)
      for (final (id, op) in b.definitions) id: op,
  };

  // A fill and its empty arm join immediately. Walk the uninterrupted
  // row back to its header, then prove the first and next indices.
  BasicBlock<MirOp>? guard(BasicBlock<MirOp> fill, FillBits op) {
    final gate = incoming[fill.id]?.singleOrNull;
    if (gate == null ||
        fill.parameters.isNotEmpty ||
        op.bit != 1 ||
        gate.parameters.singleOrNull != op.start ||
        gate.definitions.length != 1 ||
        gate.end is! Branch ||
        fill.end is! Jump) {
      return null;
    }
    final test = gate.end as Branch;
    final exit = (fill.end as Jump).edge;
    final (id, cmp) = gate.definitions.single;
    if (id != test.condition ||
        cmp is! IntLess ||
        cmp.left != op.last ||
        cmp.right != op.start ||
        test.no.block != fill.id ||
        test.yes.block != exit.block ||
        test.yes.arguments.indexed.any((p) => exit.arguments[p.$1] != p.$2) ||
        !_onlyTest(body, gate, id) ||
        !_binaryBytes(body, op.list, ops, writer: fill)) {
      return null;
    }
    final source = incoming[gate.id]?.singleOrNull;
    if (source == null || source.end is! Jump) return null;
    final initial = ops[(source.end as Jump).edge.arguments.single];
    if (initial is! IntAdd ||
        initial.left != op.step ||
        initial.right != op.step) {
      return null;
    }
    var row = source;
    final seen = <BlockId>{};
    while (seen.add(row.id)) {
      final pred = incoming[row.id]?.singleOrNull;
      if (pred == null) return null;
      if (pred.end is Branch) {
        final end = pred.end as Branch;
        if (end.no.block != row.id || end.yes.block == row.id) return null;
        final cmp = ops[end.condition];
        if (cmp is! IntLess || cmp.left != op.last || cmp.right != op.step) {
          return null;
        }
        return _order(pred, gate, fill, op) ? gate : null;
      }
      row = pred;
    }
    return null;
  }

  bool _order(
    BasicBlock<MirOp> head,
    BasicBlock<MirOp> gate,
    BasicBlock<MirOp> fill,
    FillBits op,
  ) {
    final array = ops[op.list];
    if (array is! NewByteList) return false;
    final size = ops[array.length];
    if (size is! IntAdd ||
        size.left != op.last ||
        !_literalIs(ops[size.right], 1)) {
      return false;
    }
    var cursor = op.step;
    if (ops[cursor] case ScanBytes(:final list, :final start, :final length)) {
      if (list != op.list ||
          length != array.length ||
          !head.definitions.any((d) => d.$1 == cursor)) {
        return false;
      }
      cursor = start;
    }
    final at = head.parameters.indexOf(cursor);
    if (at < 0) return false;
    final entries = incoming[head.id]!;
    if (entries.length != 2) return false;
    for (final b in entries) {
      if (!b.definitions.any((d) => d.$1 == op.list)) continue;
      if (b.end is! Jump ||
          !_literalIs(ops[(b.end as Jump).edge.arguments[at]], 2)) {
        return false;
      }
      return _advances(
        head,
        cursor,
        (fill.end as Jump).edge,
        blocks,
        row: (hit: op.step, from: {gate.id, fill.id}, incoming: incoming),
      );
    }
    return false;
  }
}
