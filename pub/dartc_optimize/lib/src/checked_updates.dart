part of '../dartc_optimize.dart';

/// Two accumulators with equal seeds can share an affine prefix when
/// their updates agree on every trip. Keep the original loop for unequal
/// seeds, the first exceptional index, and any incomplete final group.
MirFunction? _checkedUpdates(MirFunction f, _LoopGraph graph) {
  final entry = f.blocks.first, header = f.blocks[1];
  final start = entry.end, test = header.end;
  final params = header.parameters;
  if (start is! Jump ||
      start.edge.block != header.id ||
      test is! Branch ||
      params.length != 3 ||
      header.definitions.any((d) => d.$2 is! IntLess && d.$2 is! IntLiteral)) {
    return null;
  }
  final less = graph.ops[test.condition];
  if (less is! IntLess || !f.parameters.contains(less.right)) return null;
  final counter = params.indexOf(less.left);
  if (counter < 0 || !_literalIs(graph.ops[start.edge.arguments[counter]], 0)) {
    return null;
  }
  final states = [
    for (var i = 0; i < params.length; i++)
      if (i != counter) i,
  ];
  final [state, twin] = states;
  final path = _EqualPath(f, graph, less.left);
  path.names[params[twin]] = params[state];
  final step = path.follow(test.yes, header.id);
  if (step == null || !path.checked) return null;
  final loop = _induction(start, header, step, graph.ops);
  if (loop == null || loop.index != counter || loop.stride != 1) return null;
  final back = (step.end as Jump).edge.arguments;
  final next = back[state];
  if (next != back[twin]) return null;
  final low = _lowMask(graph.ops, next);
  final mask = low == null ? -1 : (graph.ops[low.right] as IntLiteral).value;
  final formula = _formula(
    step,
    graph.ops,
    params[state],
    less.left,
    next,
    mask,
  );
  if (formula == null || formula.a == 0) return null;
  return _GroupUpdates(
    f,
    mask,
    counter,
    state,
    null,
  ).build(loop.stop, formula, graph.ops, twin: twin, until: path.until);
}

/// Check a single path under the equality hypothesis. Number pure integer
/// expressions by operation and operands. A branch must either compare
/// identical words or exclude a single loop-invariant index. No other
/// path, and no action on it, is discarded by the prefix.
final class _EqualPath(
  final MirFunction f,
  final _LoopGraph graph,
  final ValueId index,
) {
  final names = <ValueId, ValueId>{};
  final expressions = <(Type, int, ValueId?), ValueId>{};
  ValueId? until;
  var checked = false;

  ValueId read(ValueId id) => names[id] ?? id;

  Edge? _branch(Branch branch) {
    var condition = graph.ops[read(branch.condition)];
    if (condition is! WordEquals) return null;
    if (graph.ops[read(condition.left)] case final WordEquals inner
        when _literalIs(graph.ops[read(condition.right)], 0)) {
      condition = inner;
      branch = Branch(branch.condition, branch.no, branch.yes);
    }
    final a = read(condition.left), b = read(condition.right);
    if (a == b) {
      checked = true;
      return branch.yes;
    }
    final limit = a == index
        ? b
        : b == index
        ? a
        : null;
    if (limit == null ||
        !f.parameters.contains(limit) ||
        until != null && until != limit) {
      return null;
    }
    until = limit;
    return branch.no;
  }

  BasicBlock<MirOp>? follow(Edge initial, BlockId header) {
    final visited = <BlockId>{};
    final defs = <(ValueId, MirOp)>[];
    var edge = initial;
    while (edge.block != header) {
      if (!visited.add(edge.block)) return null;
      final b = graph.blocks[edge.block]!;
      for (final (i, p) in b.parameters.indexed) {
        names[p] = read(edge.arguments[i]);
      }
      for (final (id, original) in b.definitions) {
        if (original is ConstantReference ||
            original is NullLiteral ||
            original is WordEquals) {
          continue;
        }
        final op = original.withInputs(read);
        final key = switch (op) {
          IntLiteral(:final value) => (IntLiteral, value, null),
          IntAdd(:final left, :final right) ||
          IntSubtract(:final left, :final right) ||
          IntMultiply(:final left, :final right) ||
          IntAnd(
            :final left,
            :final right,
          ) => (op.runtimeType, left.index, right),
          _ => null,
        };
        if (key == null) return null;
        final prior = expressions[key] ??= id;
        if (id == prior) {
          defs.add((id, op));
        } else {
          names[id] = prior;
        }
      }
      final next = switch (b.end) {
        Return() || Catch() || Stop() || Unreachable() => null,
        Jump(:final edge) => edge,
        final Branch check => _branch(check),
      };
      if (next == null) return null;
      edge = next;
    }
    return BasicBlock(
      initial.block,
      [],
      defs,
      Jump(Edge(header, edge.arguments.map(read))),
    );
  }
}

extension on _GroupUpdates {
  /// Use the lesser of the trip count and any nonnegative exceptional
  /// index. An index before zero can never interrupt a forward count.
  BasicBlock<MirOp> _guard(
    List<BasicBlock<MirOp>> blocks,
    BasicBlock<MirOp> entry,
    int twin,
    ValueId stop,
    ValueId? until,
    ValueId bound,
  ) {
    final fast = BlockId(body.blockLimit + 2);
    final negative = BlockId(fast.index + 1), earlier = BlockId(fast.index + 2);
    final args = (entry.end as Jump).edge.arguments;
    final defs = [...entry.definitions];
    final same = define(defs, WordEquals(args[state], args[twin]));
    blocks.add(
      BasicBlock(
        entry.id,
        entry.parameters,
        defs,
        Branch(
          same,
          Edge(until == null ? fast : negative),
          (entry.end as Jump).edge,
        ),
      ),
    );
    if (until == null) return BasicBlock(fast, [], [], entry.end);
    final zero = args[counter];
    final past = value(), first = value();
    final all = Edge(fast, [stop]);
    blocks.add(
      BasicBlock(negative, [], [
        (past, IntLess(until, zero)),
      ], Branch(past, all, Edge(earlier))),
    );
    blocks.add(
      BasicBlock(earlier, [], [
        (first, IntLess(until, stop)),
      ], Branch(first, Edge(fast, [until]), all)),
    );
    return BasicBlock(fast, [bound], [], entry.end);
  }
}
