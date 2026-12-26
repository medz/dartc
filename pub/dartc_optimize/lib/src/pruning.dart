part of '../dartc_optimize.dart';

/// Drops scalars and reads of memory that nothing uses. Returns, branches and
/// the arguments of all edges are uses, also of those back. No such value leads
/// back to itself, so one that is unused starts with one that nothing reads.
/// So does a call among [calls], which do nothing but compute a word.
List<BasicBlock<MirOp>> pruneScalars(
  List<BasicBlock<MirOp>> blocks, {
  Set<ValueId> calls = const {},
}) {
  var limit = 0;
  for (final b in blocks) {
    for (final (v, _) in b.definitions) {
      if (v.index >= limit) limit = v.index + 1;
    }
  }
  final reads = Int32List(limit);
  void read(ValueId v) {
    if (v.index < limit) reads[v.index]++;
  }

  for (final b in blocks) {
    for (final (_, op) in b.definitions) {
      op.inputs.forEach(read);
    }
    b.end.inputs.forEach(read);
  }
  bool unused((ValueId, MirOp) definition) =>
      reads[definition.$1.index] == 0 &&
      (definition.$2 is RecordOp ||
          _onlyReads(definition.$2.effects) ||
          calls.contains(definition.$1));
  final pending = [
    for (final b in blocks)
      for (final d in b.definitions)
        if (unused(d)) d,
  ];
  if (pending.isEmpty) return blocks;
  final ops = ValueTable<MirOp>(limit);
  for (final b in blocks) {
    for (final (v, op) in b.definitions) {
      ops[v] = op;
    }
  }
  while (pending.isNotEmpty) {
    for (final v in pending.removeLast().$2.inputs) {
      final op = ops[v];
      if (op == null) continue;
      reads[v.index]--;
      if (unused((v, op))) pending.add((v, op));
    }
  }
  return [
    for (final b in blocks)
      b.definitions.any(unused)
          ? b.changed(definitions: b.definitions.where((d) => !unused(d)))
          : b,
  ];
}

/// Whether an operation with the effects [e] does nothing but give a value.
bool _onlyReads(Effects e) =>
    e.result == .value &&
    e.writes.isEmpty &&
    e.allocates.isEmpty &&
    !(e.calls || e.collects);
