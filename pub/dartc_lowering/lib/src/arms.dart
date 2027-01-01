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
  final own = body.blockTable, changed = BlockTable<BasicBlock<MirOp>>();
  BasicBlock<MirOp> at(BlockId id) => changed[id] ?? own[id]!;
  final shared = <ValueId, ValueId>{};
  var next = body.valueLimit;
  // A branch tests a comparison before it without making its result. That of
  // one before both branches would be a word.
  bool onlyTests(BasicBlock<MirOp> arm, ValueId value, MirOp op) =>
      arm.end is Branch &&
      _comparesNumbers(op) &&
      arm.end.inputs.contains(value) &&
      body.usesOf(value) == 1;
  bool private(Edge edge) => edge.arguments.isEmpty && entries[edge.block] == 1;
  // An arm can itself end in a branch, whose block comes later.
  for (final BasicBlock(:id) in body.blocks) {
    final block = at(id), end = block.end;
    if (end is! Branch || !private(end.yes) || !private(end.no)) continue;
    final a = at(end.yes.block), b = at(end.no.block);
    final common = <(ValueId, MirOp)>[];
    for (final (i, (value, op)) in a.definitions.indexed) {
      if (i == b.definitions.length) break;
      final (other, same) = b.definitions[i];
      if (a.catches(value) || b.catches(other)) break;
      if (onlyTests(a, value, op) && onlyTests(b, other, same)) break;
      if (!_sameEffect(op, same, (v) => shared[v] ?? v)) break;
      final kept = ValueId(next++);
      shared[value] = shared[other] = kept;
      common.add((kept, op.alsoAt(same.sourceLine)));
    }
    if (common.isEmpty) continue;
    changed[id] = _withDefinitions(block, block.definitions.followedBy(common));
    for (final arm in [a, b]) {
      changed[arm.id] = _withDefinitions(
        arm,
        arm.definitions.skip(common.length),
      );
    }
  }
  if (shared.isEmpty) return body;
  ValueId use(ValueId v) => shared[v] ?? v;
  return body.withBlocks([
    for (final BasicBlock(:id) in body.blocks) at(id).reading(use),
  ]);
}

BasicBlock<MirOp> _withDefinitions(
  BasicBlock<MirOp> b,
  Iterable<(ValueId, MirOp)> definitions,
) => b.changed(definitions: definitions);

bool _comparesNumbers(MirOp op) => switch (op) {
  IntLess() || IntBelow() || WordEquals() || IsNull() => true,
  DoubleLess() || DoubleEquals() => true,
  _ => false,
};

/// Whether [b] does what [a] does, where [use] gives the value of [a] that
/// stands for one of [b].
bool _sameEffect(MirOp a, MirOp b, ValueId Function(ValueId) use) {
  if (a.form != b.form) return false;
  final line = a.sourceLine, other = b.sourceLine;
  if (line != other && !(line ?? other)!.isNoted) return false;
  final left = a.inputs, right = b.inputs;
  return [for (final (i, v) in left.indexed) use(v) == use(right[i])]
      .every((same) => same);
}
