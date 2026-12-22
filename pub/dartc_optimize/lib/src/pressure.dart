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
        switch (b.end) {
          Jump(:final edge) => Jump(pass(edge)),
          Branch(:final condition, :final yes, :final no) => Branch(
            condition,
            pass(yes),
            pass(no),
          ),
          final end => end,
        },
        cold: b.cold,
      ),
  ]);
  return _substitute(shorter, const {}, shorter.valueLimit, aliases: aliases);
}

/// Computes a sum in the one block that needs it. Otherwise it would occupy
/// a register over every call before that block. Its operands must be live
/// there anyway, so that moving it keeps nothing else alive for longer.
MirFunction _sinkSums(MirFunction body) {
  final dominators = Dominators(body.blocks);
  final sums = <ValueId, (BlockId, MirOp)>{};
  final homes = <ValueId, BlockId>{};
  final uses = <ValueId, Set<BlockId>>{};
  for (final b in body.blocks) {
    void use(ValueId v) => (uses[v] ??= {}).add(b.id);
    for (final p in b.parameters) {
      homes[p] = b.id;
    }
    for (final (id, op) in b.definitions) {
      homes[id] = b.id;
      if (op is IntAdd || op is IntSubtract) sums[id] = (b.id, op);
      mirInputs(op).forEach(use);
    }
    b.end.inputs.forEach(use);
    for (final e in b.end.edges) {
      e.arguments.forEach(use);
    }
  }
  final literals = {
    for (final b in body.blocks)
      for (final (id, op) in b.definitions)
        if (op is IntLiteral) id,
  };
  final moved = <BlockId, List<(ValueId, MirOp)>>{}, gone = <ValueId>{};
  for (final MapEntry(key: id, value: (home, op)) in sums.entries) {
    final target = uses[id]?.singleOrNull;
    if (target == null || target == home || !dominators.reaches(home)) continue;
    final around = dominators.loops.values.where((l) => l.contains(target));
    bool live(ValueId v) =>
        literals.contains(v) ||
        uses[v]!.contains(target) ||
        around.any((l) => !l.contains(homes[v]));
    if (around.every((l) => l.contains(home)) && mirInputs(op).every(live)) {
      (moved[target] ??= []).add((id, op));
      gone.add(id);
    }
  }
  if (gone.isEmpty) return body;
  return body.withBlocks([
    for (final b in body.blocks)
      BasicBlock(
        b.id,
        b.parameters,
        [...?moved[b.id], ...b.definitions.where((d) => !gone.contains(d.$1))],
        b.end,
        cold: b.cold,
      ),
  ]);
}
