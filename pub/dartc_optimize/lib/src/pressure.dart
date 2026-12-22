part of '../dartc_optimize.dart';

/// Loop parameters that enter with the same value and change by the same
/// step are one variable. A list built by one addition per iteration has
/// such a length beside the counter.
MirFunction _mergeCounters(MirFunction body) {
  final loops = Dominators(body.blocks).loops;
  if (loops.isEmpty) return body;
  final graph = _LoopGraph(body);
  final aliases = <ValueId, ValueId>{};
  for (final header in loops.keys) {
    // A call also enters the first block.
    if (header == body.blocks.first.id) continue;
    final parameters = graph.blocks[header]!.parameters;
    for (final (i, p) in parameters.indexed) {
      for (final (j, q) in parameters.take(i).indexed) {
        if (aliases.containsKey(q)) continue;
        final same = graph.incoming[header]!.every((b) {
          final edge = b.end.edges.where((e) => e.block == header);
          return edge.every(
            (e) => loops[header]!.contains(b.id)
                ? _sameStep(graph.ops, e.arguments[i], p, e.arguments[j], q)
                : _sameWord(graph.ops, e.arguments[i], e.arguments[j]),
          );
        });
        if (same) {
          aliases[p] = q;
          break;
        }
      }
    }
  }
  if (aliases.isEmpty) return body;
  return _withoutParameters(body, aliases);
}

bool _sameWord(Map<ValueId, MirOp> ops, ValueId a, ValueId b) =>
    a == b ||
    switch ((ops[a], ops[b])) {
      (IntLiteral(value: final x), IntLiteral(value: final y)) => x == y,
      _ => false,
    };

/// Whether [next] adds to [p] what [other] adds to [q].
bool _sameStep(
  Map<ValueId, MirOp> ops,
  ValueId next,
  ValueId p,
  ValueId other,
  ValueId q,
) => switch ((ops[next], ops[other])) {
  (
    IntAdd(left: final a, right: final x),
    IntAdd(left: final b, right: final y),
  ) =>
    a == p && b == q && _sameWord(ops, x, y),
  _ => _sameWord(ops, next, other) || next == p && other == q,
};

/// Replace parameters by [aliases] and drop their arguments.
MirFunction _withoutParameters(
  MirFunction body,
  Map<ValueId, ValueId> aliases,
) {
  final kept = {
    for (final b in body.blocks)
      if (b.parameters.any(aliases.containsKey))
        b.id: [
          for (final (i, p) in b.parameters.indexed)
            if (!aliases.containsKey(p)) i,
        ],
  };
  Edge pass(Edge e) => switch (kept[e.block]) {
    final places? => Edge(e.block, [for (final i in places) e.arguments[i]]),
    null => e,
  };
  final shorter = body.withBlocks([
    for (final b in body.blocks)
      BasicBlock(
        b.id,
        b.parameters.where((p) => !aliases.containsKey(p)),
        b.definitions,
        b.end.mapEdges(pass),
        cold: b.cold,
      ),
  ]);
  return _substitute(shorter, const {}, shorter.valueLimit, aliases: aliases);
}
