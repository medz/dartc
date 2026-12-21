part of 'allocation.dart';

extension LeafLayout on RegisterAllocation {
  /// Let a reference walk fall through to its test. A jump back to the
  /// test followed by a taken branch otherwise costs two transfers per link.
  /// Keep the entry and any exit served before its prologue in place.
  List<BasicBlock<WordOp>> layout({BlockId? earlyExit}) {
    final blocks = function.blocks;
    final walks = <BlockId, BasicBlock<WordOp>>{};
    final defaults = <BlockId>{};
    if (references.isNotEmpty) {
      // Let a non-null reference continue to its field read. A constant
      // default has no other work to do before its jump to the join.
      for (var i = 0; i + 2 < blocks.length; i++) {
        final next = blocks[i + 1], other = blocks[i + 2];
        if ((blocks[i].end, next.end, other.end)
            case (
              Branch(:final condition, :final yes, :final no),
              Jump(edge: final a),
              Jump(edge: final b),
            )
            when yes.block == next.id &&
                no.block == other.id &&
                a.block == b.block &&
                a.block != other.id &&
                !other.cold &&
                next.definitions.every((d) => d.$2 is ConstI64)) {
          if (comparisons[condition] case EqualI64(:final left, :final right)
              when references.contains(left) && constants[right] == 0) {
            defaults.add(next.id);
          }
        }
      }
      for (final b in blocks.skip(1)) {
        if (b.end case Jump(:final edge) || Branch(yes: final edge)
            when edge.block != b.id &&
                !b.cold &&
                b.id != earlyExit &&
                b.definitions.any((d) => d.$2 is LoadReference)) {
          walks[edge.block] = b;
        }
      }
    }
    final before = <BlockId, BasicBlock<WordOp>>{};
    final moved = <BasicBlock<WordOp>>{};
    for (final header in blocks.skip(1)) {
      final step = walks[header.id];
      if (step != null &&
          !before.containsKey(step.id) &&
          !moved.contains(header) &&
          !header.cold &&
          header.id != earlyExit &&
          header.end is Branch &&
          header.end.edges.any((e) => e.block == step.id)) {
        before[header.id] = step;
        moved.add(step);
      }
    }
    bool after(BasicBlock<WordOp> b) =>
        b.id != blocks.first.id && (b.cold || defaults.contains(b.id));
    return _loopOrder([
      for (final b in blocks)
        if (!after(b) && b.id != earlyExit && !moved.contains(b)) ...[
          ?before[b.id],
          b,
        ],
      for (final b in blocks)
        if (after(b) && b.id != earlyExit) b,
      if (earlyExit != null) blocks.firstWhere((b) => b.id == earlyExit),
    ]);
  }

  // The one fall-through exit provides the ABI result. A tail edge
  // may lead back to the site's original call. It needs no frame here.
  bool _exit(BasicBlock<WordOp> block) => switch (block.end) {
    Return(:final value) => !tailCalls.contains(value),
    _ => false,
  };

  bool get canFallThrough =>
      !calls &&
      saved.isEmpty &&
      slots == 0 &&
      bufferBytes == 0 &&
      function.blocks.where(_exit).length == 1;

  List<BasicBlock<WordOp>> fallThroughOrder() {
    final blocks = layout();
    if (_exit(blocks.last)) return blocks;
    return [
      for (final b in blocks)
        if (!_exit(b)) b,
      blocks.singleWhere(_exit),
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
      // A counted indirect call also benefits from falling directly into
      // its decrement and test, without an extra taken branch on each trip.
      if (!test.definitions.any((d) => d.$2 is SignedLessI64) &&
          !(step.definitions.any((d) => d.$2 is CallAddress) &&
              test.definitions.any((d) => d.$2 is EqualI64))) {
        continue;
      }
      if (!(end.yes.block == next.id && end.no.block == exit ||
          end.no.block == next.id && end.yes.block == exit)) {
        continue;
      }
      // A branch selecting the load for this iteration can also serve as
      // the back edge. Fall through from the load to the step and test.
      final arm = blocks[i - 1];
      if (arm.end case Jump(:final edge)
          when edge.block == step.id &&
              i - 1 > j + 1 &&
              !arm.cold &&
              !placed.contains(arm.id) &&
              resumes.contains(arm.id) &&
              arm.definitions.lastOrNull?.$2 is LoadWord) {
        groups[test.id] = [arm, step, test];
        placed.add(arm.id);
      } else {
        // Prefer the header position if an inner branch can resume the loop.
        groups[resumes.contains(step.id) ? test.id : step.id] = [step, test];
      }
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

/// The first and last position in [blocks] of each loop around no other.
/// Blocks that rarely run are not part of it.
Iterable<(int, int)> innerLoops(List<BasicBlock<WordOp>> blocks) sync* {
  final at = {for (final (i, b) in blocks.indexed) b.id: i};
  if (!blocks.indexed.any(
    (b) => b.$2.end.edges.any((e) => at[e.block]! <= b.$1),
  )) {
    return;
  }
  final dominators = Dominators(blocks);
  final sources = <BlockId, List<BlockId>>{};
  final ends = <BlockId, List<BlockId>>{};
  for (final b in blocks) {
    if (!dominators.reaches(b.id)) continue;
    for (final e in b.end.edges) {
      (sources[e.block] ??= []).add(b.id);
      if (dominators.dominates(e.block, b.id)) {
        (ends[e.block] ??= []).add(b.id);
      }
    }
  }
  for (final MapEntry(key: header, value: pending) in ends.entries) {
    final body = {header};
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (body.add(id)) pending.addAll(sources[id]!);
    }
    if (body.any((id) => id != header && ends.containsKey(id))) continue;
    final places = [
      for (final id in body)
        if (!blocks[at[id]!].cold) at[id]!,
    ]..sort();
    if (places.isNotEmpty) yield (places.first, places.last);
  }
}
