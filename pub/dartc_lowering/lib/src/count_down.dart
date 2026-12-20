part of '../dartc_lowering.dart';

/// A counter that only steps by one while it is below an invariant bound,
/// and only decides when its loop leaves, becomes the number of passes
/// left plus one. The header subtracts one and leaves at zero, so a target
/// can step and test in one instruction. This happens as the function is
/// lowered, after every analysis has seen the counter, which gets a fresh
/// value so that no fact about it carries over.
///
/// From `i` below `n` the loop passes `n - i` times, which fits 64 bits
/// without a sign, and none from `i` at or above `n`. Entering with that
/// count plus one, wrapped, leaves after as many passes. A step from `i`
/// below `n` cannot wrap, and `n - (i + 1) + 1` is the `n - i` the header
/// computes.
/// The indexes are built again only after a rewrite.
MirFunction _countDownLoops(MirFunction body) {
  var f = body;
  var index = _CountIndex(f);
  for (final header in body.blocks) {
    if (header.end is! Branch) continue;
    if (_countDown(f, index, header.id) case final rewritten?) {
      f = rewritten;
      index = _CountIndex(f);
    }
  }
  return f;
}

final class _CountIndex(final MirFunction f) {
  late final blocks = f.indexBlocks();
  late final ops = f.indexDefinitions();
  late final hasForeignCalls = ops.values.any((op) => op is ForeignCall);
  late final uses = _useCounts(f);
  late final incoming = () {
    final parents = <BlockId, List<BasicBlock<MirOp>>>{};
    for (final b in f.blocks) {
      for (final e in b.end.edges) {
        (parents[e.block] ??= []).add(b);
      }
    }
    return parents;
  }();
}

MirFunction? _countDown(MirFunction f, _CountIndex index, BlockId id) {
  final _CountIndex(:blocks, :ops) = index;
  final header = blocks[id]!;
  if (header.end case Branch(:final condition, :final yes, :final no)) {
    if (ops[condition] case IntLess(left: final i, right: final n)
        when header.parameters.contains(i) &&
            !header.parameters.contains(n) &&
            !header.definitions.any((d) => d.$1 == n)) {
      final uses = index.uses;
      final at = header.parameters.indexOf(i);
      final step = _stepOf(f, ops, i);
      if (step == null ||
          uses[i] != 2 ||
          uses[condition] != 1 ||
          uses[step.id] != 1 ||
          yes.block == no.block ||
          no.block == id ||
          _reachedBefore(blocks, no.block, id).contains(step.block)) {
        return null;
      }
      final stepping = blocks[step.block]!;
      if (!stepping.end.edges.any(
        (e) => e.block == id && e.arguments[at] == step.id,
      )) {
        return null;
      }
      return _countCalls(index, header, at, n, stepping) ??
          _countingDown(f, header, at, n, step.id, condition);
    }
  }
  return null;
}

/// The block and value of the one `i + 1`.
({BlockId block, ValueId id})? _stepOf(
  MirFunction f,
  Map<ValueId, MirOp> ops,
  ValueId i,
) {
  for (final b in f.blocks) {
    for (final (id, op) in b.definitions) {
      if (op case IntAdd(:final left, :final right)
          when left == i && _isOne(ops[right])) {
        return (block: b.id, id: id);
      }
    }
  }
  return null;
}

bool _isOne(MirOp? op) => op is IntLiteral && op.value == 1;

Map<ValueId, int> _useCounts(MirFunction f) {
  final uses = <ValueId, int>{};
  void use(ValueId v) => uses[v] = (uses[v] ?? 0) + 1;
  for (final b in f.blocks) {
    for (final (_, op) in b.definitions) {
      mirInputs(op).forEach(use);
    }
    b.end.inputs.forEach(use);
  }
  return uses;
}

/// The blocks [from] reaches without passing [header].
Set<BlockId> _reachedBefore(
  Map<BlockId, BasicBlock<MirOp>> blocks,
  BlockId from,
  BlockId header,
) {
  final seen = <BlockId>{};
  final pending = [from];
  while (pending.isNotEmpty) {
    final b = pending.removeLast();
    if (b == header || !seen.add(b)) continue;
    pending.addAll(blocks[b]!.end.edges.map((e) => e.block));
  }
  return seen;
}

MirFunction _countingDown(
  MirFunction f,
  BasicBlock<MirOp> header,
  int at,
  ValueId n,
  ValueId step,
  ValueId condition,
) {
  var next = f.valueLimit;
  ValueId fresh() => ValueId(next++);
  final ops = f.indexDefinitions();
  final remaining = fresh(), left = fresh();
  // The count left before each entry from outside the loop.
  Edge enter(Edge edge, List<(ValueId, MirOp)> definitions) {
    if (edge.block != header.id) return edge;
    final start = edge.arguments[at];
    if (start == step) {
      return Edge(edge.block, [...edge.arguments]..[at] = left);
    }
    // From zero, the span is the bound itself.
    final fromZero = switch (ops[start]) {
      IntLiteral(value: 0) => true,
      _ => false,
    };
    final below = fresh(), span = fromZero ? n : fresh(), passes = fresh();
    final one = fresh(), count = fresh();
    definitions.addAll([
      (below, IntLess(start, n)),
      if (!fromZero) (span, IntSubtract(n, start)),
      (passes, IntMultiply(span, below)),
      (one, IntLiteral(1)),
      (count, IntAdd(passes, one)),
    ]);
    return Edge(edge.block, [...edge.arguments]..[at] = count);
  }

  final blocks = <BasicBlock<MirOp>>[];
  for (final b in f.blocks) {
    final definitions = [
      for (final d in b.definitions)
        if (d.$1 != step && (b != header || d.$1 != condition)) d,
    ];
    var end = switch (b.end) {
      Jump(:final edge) => Jump(enter(edge, definitions)),
      Branch(:final condition, :final yes, :final no) => Branch(
        condition,
        enter(yes, definitions),
        enter(no, definitions),
      ),
      final Return end => end,
    };
    if (b == header) {
      final one = fresh(), zero = fresh(), done = fresh();
      definitions.addAll([
        (one, IntLiteral(1)),
        (left, IntSubtract(remaining, one)),
        (zero, IntLiteral(0)),
        (done, WordEquals(left, zero)),
      ]);
      final Branch(:yes, :no) = end as Branch;
      end = Branch(done, no, yes);
    }
    final parameters = b == header
        ? ([...b.parameters]..[at] = remaining)
        : b.parameters;
    blocks.add(BasicBlock(b.id, parameters, definitions, end, cold: b.cold));
  }
  return f.withBlocks(blocks);
}
