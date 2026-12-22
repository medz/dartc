part of '../dartc_lowering.dart';

/// Moves what both arms of a branch start with before the branch. Each path
/// still does the same work in the same order, and only one copy remains.
/// This happens as the function is lowered, after every analysis has seen the
/// arms. The shared results get fresh values, so that no fact about one arm
/// carries over.
MirFunction _shareArms(MirFunction body) {
  final entries = <BlockId, int>{};
  for (final edge in body.blocks.expand((b) => b.end.edges)) {
    entries[edge.block] = (entries[edge.block] ?? 0) + 1;
  }
  final byId = body.indexBlocks();
  final shared = <ValueId, ValueId>{};
  var next = body.valueLimit;
  bool private(Edge edge) => edge.arguments.isEmpty && entries[edge.block] == 1;
  // An arm can itself end in a branch, whose block comes later.
  for (final BasicBlock(:id) in body.blocks) {
    final block = byId[id]!, end = block.end;
    if (end is! Branch || !private(end.yes) || !private(end.no)) continue;
    final a = byId[end.yes.block]!, b = byId[end.no.block]!;
    final common = <(ValueId, MirOp)>[];
    for (final (i, (value, op)) in a.definitions.indexed) {
      if (i == b.definitions.length) break;
      final (other, same) = b.definitions[i];
      if (!_sameEffect(op, same, (v) => shared[v] ?? v)) break;
      final kept = ValueId(next++);
      shared[value] = shared[other] = kept;
      common.add((kept, op));
    }
    if (common.isEmpty) continue;
    byId[id] = _withDefinitions(block, block.definitions.followedBy(common));
    for (final arm in [a, b]) {
      byId[arm.id] = _withDefinitions(arm, arm.definitions.skip(common.length));
    }
  }
  if (shared.isEmpty) return body;
  ValueId use(ValueId v) => shared[v] ?? v;
  return body.withBlocks([
    for (final BasicBlock(:id) in body.blocks)
      if (byId[id] case final b?)
        BasicBlock(
          id,
          b.parameters,
          [for (final (v, op) in b.definitions) (v, op.withInputs(use))],
          mapTransfer(b.end, use, (id) => id),
          cold: b.cold,
        ),
  ]);
}

BasicBlock<MirOp> _withDefinitions(
  BasicBlock<MirOp> b,
  Iterable<(ValueId, MirOp)> definitions,
) => BasicBlock(b.id, b.parameters, definitions, b.end, cold: b.cold);

/// Whether [b] does what [a] does, where [use] gives the value of [a] that
/// stands for one of [b].
bool _sameEffect(MirOp a, MirOp b, ValueId Function(ValueId) use) {
  final alike = switch ((a, b)) {
    (IntLiteral x, IntLiteral y) => x.value == y.value,
    (NullLiteral(), NullLiteral()) || (IsNull(), IsNull()) => true,
    (BinaryWord(), BinaryWord()) => a.runtimeType == b.runtimeType,
    (NewInstance x, NewInstance y) =>
      x.classTag == y.classTag &&
          x.fields == y.fields &&
          x.storage == y.storage,
    (ReadField x, ReadField y) =>
      x.field == y.field && x.reference == y.reference,
    (WriteField x, WriteField y) =>
      x.field == y.field && x.reference == y.reference,
    _ => false,
  };
  if (!alike) return false;
  final left = a.inputs, right = b.inputs;
  return [for (final (i, v) in left.indexed) use(v) == use(right[i])]
      .every((same) => same);
}
