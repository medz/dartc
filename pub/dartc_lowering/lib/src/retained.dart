part of '../dartc_lowering.dart';

/// Drops each use that only retains a reference since a point behind which
/// nothing collects: where the reference was made or last used. Often nothing
/// else reads the owner of an address, which then is not loaded at all.
List<BasicBlock<WordOp>> _withoutIdleRetains(List<BasicBlock<WordOp>> blocks) {
  if (!blocks.any((b) => b.definitions.any((d) => d.$2 is RetainReference))) {
    return blocks;
  }
  final incoming = <BlockId, List<BasicBlock<WordOp>>>{};
  for (final b in blocks) {
    for (final edge in b.end.edges) {
      (incoming[edge.block] ??= []).add(b);
    }
  }
  bool retains(BasicBlock<WordOp> block, int at, ValueId value) {
    final passed = <BlockId>{};
    final pending = [(block, at)];
    while (pending.isNotEmpty) {
      final (b, end) = pending.removeLast();
      switch (_collectsSince(value, b, end)) {
        case true:
          return true;
        case false:
          continue;
        case null:
          for (final from in incoming[b.id] ?? const <BasicBlock<WordOp>>[]) {
            if (passed.add(from.id)) {
              pending.add((from, from.definitions.length));
            }
          }
      }
    }
    return false;
  }

  return [
    for (final b in blocks)
      b.changed(
        definitions: [
          for (final (i, d) in b.definitions.indexed)
            if (switch (d.$2) {
              RetainReference(:final value) => retains(b, i, value),
              _ => true,
            })
              d,
        ],
      ),
  ];
}

/// Whether something collects between the last definition or other use of
/// [value] in [block] before [end] and that. Null if the block has neither.
bool? _collectsSince(ValueId value, BasicBlock<WordOp> block, int end) {
  if (end == block.definitions.length && block.end.inputs.contains(value)) {
    return false;
  }
  for (var i = end - 1; i >= 0; i--) {
    final (id, op) = block.definitions[i];
    if (id == value) return false;
    if (op.effects.collects) return true;
    if (op is! RetainReference && op.inputs.contains(value)) return false;
  }
  return block.parameters.contains(value) ? false : null;
}
