part of '../dartc_lowering.dart';

/// Returns from each block that ends with a call straight away, where the
/// callee can return instead, if no other call needs a frame. One that never
/// returns needs none.
List<BasicBlock<WordOp>> _lastCalls(List<BasicBlock<WordOp>> blocks) {
  final empty = {
    for (final b in blocks)
      if (b.definitions.isEmpty) b.id: b,
  };
  final ends = <BlockId, Return>{};
  var found = false;
  for (final b in blocks) {
    final ops = b.definitions.map((d) => d.$2);
    if (ops.any((op) => op is StackSpace)) return blocks;
    final calls = ops.whereType<CallOp>().length;
    if (calls == 0) continue;
    final last = b.definitions.lastWhere((d) => d.$2 is! ResultLane);
    if (calls > 1 || last.$2 is! CallDirect) return blocks;
    if (b.end is Stop) continue;
    final end = _returnedBy(b.end, empty);
    final results = [
      last.$1,
      for (final (v, op) in b.definitions)
        if (op is ResultLane) v,
    ];
    final returned = end?.inputs.toList();
    if (returned == null ||
        returned.length > results.length ||
        !sameValues(returned, results)) {
      return blocks;
    }
    found |= !identical(ends[b.id] = end!, b.end);
  }
  if (!found) return blocks;
  final next = [for (final b in blocks) b.changed(end: ends[b.id])];
  final reached = Dominators(next);
  return [
    for (final b in next)
      if (reached.reaches(b.id)) b,
  ];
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
