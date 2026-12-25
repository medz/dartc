part of '../allocation.dart';

/// Returns from each block that ends with a call straight away, where the
/// callee can return instead. That call then needs no frame.
LirFunction _lastCalls(LirFunction function) {
  final empty = {
    for (final b in function.blocks)
      if (b.definitions.isEmpty) b.id: b,
  };
  final ends = <BlockId, Return>{};
  for (final b in function.blocks) {
    final ops = b.definitions.map((d) => d.$2);
    if (ops.any(_lends)) return function;
    if (b.end is! Jump || ops.whereType<CallOp>().length != 1) continue;
    final last = b.definitions.lastWhere((d) => d.$2 is! ResultLane);
    final call = last.$2;
    if (call is! CallOp || !_canEnd(call)) continue;
    final results = [
      last.$1,
      for (final (v, op) in b.definitions)
        if (op is ResultLane) v,
    ];
    if (_returnedBy(b.end, empty) case final end?
        when end.inputs.length <= results.length &&
            sameValues(end.inputs.toList(), results)) {
      ends[b.id] = end;
    }
  }
  if (ends.isEmpty) return function;
  final next = [for (final b in function.blocks) b.changed(end: ends[b.id])];
  final reached = Dominators(next);
  return function.withBlocks([
    for (final b in next)
      if (reached.reaches(b.id)) b,
  ]);
}

/// The return that [end] leads to through [empty] blocks alone.
Return? _returnedBy(Transfer end, Map<BlockId, BasicBlock<WordOp>> empty) {
  final passed = <BlockId>{};
  while (end is Jump) {
    final Edge(:block, :arguments) = end.edge;
    final next = empty[block];
    if (next == null || !passed.add(block)) return null;
    final values = Map.fromIterables(next.parameters, arguments);
    end = mapTransfer(next.end, (v) => values[v] ?? v);
  }
  return end is Return ? end : null;
}
