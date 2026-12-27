part of '../dartc_optimize.dart';

/// Drops scalars, reads of memory and new objects that nothing uses. Returns,
/// branches and the arguments of all edges are uses, also of those back. No such
/// value leads back to itself, so one that is unused starts with one that
/// nothing reads.
List<BasicBlock<MirOp>> pruneScalars(List<BasicBlock<MirOp>> blocks) {
  var limit = 0;
  for (final b in blocks) {
    for (final (v, _) in b.definitions) {
      if (v.index >= limit) limit = v.index + 1;
    }
  }
  if (limit == 0) return blocks;
  return _pruneScalars(blocks, useCounts(blocks, limit));
}

List<BasicBlock<MirOp>> _pruneScalars(
  List<BasicBlock<MirOp>> blocks,
  Int32List reads,
) {
  bool removable(MirOp op) => op is RecordOp || _onlyGives(op.effects);
  final pending = [
    for (final b in blocks)
      for (final d in b.definitions)
        if (reads[d.$1.index] == 0 && removable(d.$2)) d,
  ];
  if (pending.isEmpty) return blocks;
  final ops = ValueTable<MirOp>(reads.length);
  for (final b in blocks) {
    for (final (v, op) in b.definitions) {
      ops[v] = op;
    }
  }
  while (pending.isNotEmpty) {
    final (id, removed) = pending.removeLast();
    // A negative count distinguishes it from an unread effect.
    reads[id.index] = -1;
    for (final v in removed.inputs) {
      // A parameter has no operation, but it too lost a reader.
      if (v.index >= reads.length || --reads[v.index] != 0) continue;
      final op = ops[v];
      if (op != null && removable(op)) pending.add((v, op));
    }
  }
  bool unused((ValueId, MirOp) d) => reads[d.$1.index] < 0;
  return [
    for (final b in blocks)
      b.definitions.any(unused)
          ? b.changed(definitions: b.definitions.where((d) => !unused(d)))
          : b,
  ];
}

/// Whether an operation with the effects [e] does nothing but give a value, be
/// it a new object.
bool _onlyGives(Effects e) =>
    e.result == .value &&
    e.writes.isEmpty &&
    !e.calls &&
    (!e.collects || e.allocates.isNotEmpty);
