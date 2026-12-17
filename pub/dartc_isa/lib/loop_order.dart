part of 'allocation.dart';

extension LeafLayout on RegisterAllocation {
  /// A call site supplies no frame or return address. Require a unique
  /// fall-through exit, registers only and no transfer out of the body.
  bool get canFallThrough =>
      !calls &&
      tailCalls.isEmpty &&
      saved.isEmpty &&
      slots == 0 &&
      bufferBytes == 0 &&
      function.blocks.where((b) => b.end is Return).length == 1;

  List<BasicBlock<WordOp>> fallThroughOrder() {
    final blocks = layout();
    if (blocks.last.end is Return) return blocks;
    return [
      for (final b in blocks)
        if (b.end is! Return) b,
      blocks.singleWhere((b) => b.end is Return),
    ];
  }
}

// Keep a back edge and the following test together. Each selected group
// replaces its members at a single position. Groups never overlap.
List<BasicBlock<WordOp>> _loopOrder(List<BasicBlock<WordOp>> blocks) {
  if (blocks.length < 4) return blocks;
  final at = {for (final (i, b) in blocks.indexed) b.id: i};
  final resumes = {
    for (final b in blocks)
      if (b.end is Branch)
        for (final e in b.end.edges) e.block,
  };
  final groups = <BlockId, List<BasicBlock<WordOp>>>{};
  final placed = <BlockId>{};
  for (var i = 2; i + 1 < blocks.length; i++) {
    final step = blocks[i], exit = blocks[i + 1].id;
    final back = switch (step.end) {
      Jump(:final edge) => edge,
      Branch(:final yes, :final no) when no.block == exit => yes,
      _ => null,
    };
    if (back == null || step.cold || placed.contains(step.id)) continue;
    final j = at[back.block]!;
    if (j == 0 || j >= i || placed.contains(back.block)) continue;
    final test = blocks[j], end = test.end;
    if (end is! Branch || test.cold || test.parameters.isEmpty) continue;
    final next = blocks[j + 1];
    if (step.end is Branch) {
      // Keep both arms of an optional operation contiguous. A single
      // taken branch can now start either path through the next iteration.
      final join = at[end.yes.block]!;
      if (end.no.block != next.id ||
          join <= j + 1 ||
          join > i ||
          next.cold ||
          placed.contains(next.id) ||
          !next.end.edges.any((e) => e.block == end.yes.block)) {
        continue;
      }
      groups[step.id] = [step, test, next];
      placed.add(next.id);
    } else {
      if (!test.definitions.any((d) => d.$2 is SignedLessI64)) continue;
      if (!(end.yes.block == next.id && end.no.block == exit ||
          end.no.block == next.id && end.yes.block == exit)) {
        continue;
      }
      // Prefer the header position if an inner branch can resume the loop.
      groups[resumes.contains(step.id) ? test.id : step.id] = [step, test];
    }
    placed.add(step.id);
    placed.add(test.id);
  }
  if (groups.isEmpty) return blocks;
  return [
    for (final b in blocks)
      if (placed.contains(b.id)) ...?groups[b.id] else b,
  ];
}
