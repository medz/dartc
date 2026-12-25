part of '../dartc_lowering.dart';

/// Defines storage with references where every collecting call that can follow
/// it comes after the definition. The collector would otherwise read what an
/// earlier call left there, on a path that never made the object.
///
/// Only a value that a join or another object takes on is used outside the
/// blocks that its definition dominates.
List<BasicBlock<WordOp>> _openSpaces(
  List<BasicBlock<WordOp>> blocks,
  ValueId Function() fresh,
) {
  final spaces = [
    for (final b in blocks)
      for (final (id, op) in b.definitions)
        if (op case StackSpace(traced: [_, ...])) (b.id, id, op),
  ];
  if (spaces.isEmpty) return blocks;
  final passed = _passedOn(blocks);
  final dominators = Dominators(blocks);
  final byId = {for (final b in blocks) b.id: b};
  final opened = <BlockId, List<(ValueId, WordOp)>>{}, moved = <ValueId>{};
  for (final (block, id, op) in spaces) {
    if (!passed.contains(id)) continue;
    final users = [block, ..._collectingAfter(byId, block)];
    final home = dominators.order.lastWhere(
      (d) => users.every((user) => dominators.dominates(d, user)),
    );
    if (home == block) continue;
    moved.add(id);
    final zero = fresh();
    (opened[home] ??= []).addAll([
      (id, op),
      (zero, ConstI64(0)),
      for (final at in op.traced) (fresh(), StoreWord(id, zero, .word, at)),
    ]);
  }
  if (moved.isEmpty) return blocks;
  return [
    for (final b in blocks)
      b.changed(
        definitions: [
          for (final d in b.definitions) ...[
            // Where the call throws, nothing after it runs.
            if (b.end case Catch(:final call) when call == d.$1)
              ...?opened.remove(b.id),
            if (!moved.contains(d.$1)) d,
          ],
          ...?opened[b.id],
        ],
      ),
  ];
}

/// The values that an edge passes on or a store keeps, and what they are
/// computed from.
Set<ValueId> _passedOn(List<BasicBlock<WordOp>> blocks) {
  final sources = {
    for (final b in blocks)
      for (final (id, op) in b.definitions)
        if (op is ComputeOp) id: op,
  };
  final passed = <ValueId>{};
  final pending = [
    for (final b in blocks) ...[
      for (final (_, op) in b.definitions)
        if (op case StoreWord(:final value)) value,
      for (final edge in b.end.edges) ...edge.arguments,
    ],
  ];
  while (pending.isNotEmpty) {
    final v = pending.removeLast();
    if (passed.add(v)) pending.addAll([...?sources[v]?.inputs]);
  }
  return passed;
}

/// The blocks with a collecting call that can run after [block].
Iterable<BlockId> _collectingAfter(
  Map<BlockId, BasicBlock<WordOp>> blocks,
  BlockId block,
) {
  final seen = <BlockId>{};
  final pending = [...blocks[block]!.end.edges];
  while (pending.isNotEmpty) {
    final id = pending.removeLast().block;
    if (seen.add(id)) pending.addAll(blocks[id]!.end.edges);
  }
  return seen.where(
    (id) => blocks[id]!.definitions.any(
      (d) => d.$2 is CallOp && d.$2.effects.collects,
    ),
  );
}
