part of '../allocation.dart';

extension LeafLayout on RegisterAllocation {
  /// Whether a branch that falls through to neither block should jump on [no].
  /// The path that rarely runs then takes the second jump.
  bool prefersOther(Edge yes, Edge no, BlockId? next) =>
      no.block != next &&
      _coldBlocks.contains(yes.block) &&
      !_coldBlocks.contains(no.block);

  /// Let a reference walk fall through to its test. A jump back to the
  /// test followed by a taken branch otherwise costs two transfers per link.
  /// Keep the entry in place, and [last] behind all others. Where [nearer] is
  /// true, a jump to a near place is shorter than one to a far place.
  List<BasicBlock<WordOp>> layout({BlockId? last, bool nearer = false}) {
    final blocks = _withoutWaypoints();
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
                b.id != last &&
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
          header.id != last &&
          header.end is Branch &&
          header.end.edges.any((e) => e.block == step.id)) {
        before[header.id] = step;
        moved.add(step);
      }
    }
    bool after(BasicBlock<WordOp> b) =>
        b.id != blocks.first.id && (b.cold || defaults.contains(b.id));
    final ordered = _loopOrder(
      _stepsFirst([
        for (final b in blocks)
          if (!after(b) && b.id != last && !moved.contains(b)) ...[
            ?before[b.id],
            b,
          ],
        for (final b in blocks)
          if (after(b) && b.id != last) b,
        if (last != null) blocks.firstWhere((b) => b.id == last),
      ]),
    );
    final laid = _movesOnce(
      _testsLast(
        _armsAside(_fallThrough(ordered, fixed: last), fixed: last),
        fixed: last,
      ),
    );
    return nearer ? _detoursNear(laid, last) : laid;
  }

  /// Puts a short rare block with one way in and one way out behind the branch
  /// that leads to it, so that the jumps to it and back are short. In a loop
  /// it stays away, as the usual way then takes a jump on every trip.
  List<BasicBlock<WordOp>> _detoursNear(
    List<BasicBlock<WordOp>> blocks,
    BlockId? last,
  ) {
    final detours = <BlockId, BasicBlock<WordOp>>{
      for (final b in blocks)
        if (b.cold &&
            b.id != last &&
            b.end is Jump &&
            b.definitions.length <= _shortDetour)
          b.id: b,
    };
    if (detours.isEmpty) return blocks;
    final seen = <BlockId>{};
    for (final b in blocks) {
      for (final e in b.end.edges) {
        if (!seen.add(e.block)) detours.remove(e.block);
      }
    }
    final near = <BlockId, BasicBlock<WordOp>>{};
    for (final b in blocks) {
      if (b case BasicBlock(cold: false, end: Branch(:final yes, :final no))) {
        final first = detours[yes.block], detour = first ?? detours[no.block];
        // The moves of the usual way would then need a jump of their own.
        if (detour != null &&
            !_moves(first == null ? yes : no) &&
            function.dominators.around(b.id).isEmpty) {
          near[b.id] = detour;
        }
      }
    }
    final moved = {for (final b in near.values) b.id};
    return [
      for (final b in blocks)
        if (!moved.contains(b.id)) ...[b, ?near[b.id]],
    ];
  }

  /// The most definitions of a block that a short jump, which reaches 127
  /// bytes, gets over.
  static const _shortDetour = 5;

  /// The blocks that do more than jump on. What leads to another goes straight
  /// to where that leads. A rare one keeps its moves out of the way if the
  /// branch before it otherwise goes to the same block, and one whose
  /// parameters are read further on stays to receive them.
  List<BasicBlock<WordOp>> _withoutWaypoints() {
    final onward = <BlockId, Edge>{};
    Edge follow(Edge edge) {
      final next = onward[edge.block];
      if (next == null) return edge;
      final parameters = blockParameters[edge.block]!;
      final values = Map.fromIterables(parameters, edge.arguments);
      return follow(
        Edge(next.block, next.arguments.map((v) => values[v] ?? v)),
      );
    }

    final handlers = <BlockId>{};
    for (final BasicBlock(:end) in function.blocks) {
      if (end is Catch) handlers.addAll(end.edges.map((e) => e.block));
    }
    bool isArmBeside(BlockId id, BlockId other) => function.blocks.any(
      (b) => switch (b.end) {
        Branch(:final yes, :final no) =>
          yes.block == id && no.block == other ||
              no.block == id && yes.block == other,
        _ => false,
      },
    );
    // What most lead to is further on, so from the end each has one step to go.
    for (var i = function.blocks.length - 1; i > 0; i--) {
      final b = function.blocks[i];
      if (b.end case Jump(:final edge)
          when !handlers.contains(b.id) &&
              !b.definitions.any((d) => needed(d.$1, d.$2)) &&
              !_moves(edge) &&
              b.parameters.every(
                (p) => uses(p) == edge.arguments.where((v) => v == p).length,
              ) &&
              !(b.cold && isArmBeside(b.id, edge.block))) {
        final last = follow(edge);
        if (last.block != b.id) onward[b.id] = last;
      }
    }
    if (onward.isEmpty) return function.blocks;
    return [
      for (final b in function.blocks)
        if (!onward.containsKey(b.id)) b.changed(end: b.end.mapEdges(follow)),
    ];
  }

  /// The moves of conditional back edges as blocks of their own. Each stands
  /// before the header of its loop and falls into it, so that a trip takes
  /// one branch.
  List<BasicBlock<WordOp>> _stepsFirst(List<BasicBlock<WordOp>> blocks) {
    final steps = <BlockId, BasicBlock<WordOp>>{};
    BasicBlock<WordOp> returning(BasicBlock<WordOp> block) {
      final end = block.end;
      if (end is! Branch || block.cold) return block;
      bool returns(Edge e) => _start[e.block.index] <= _start[block.id.index];
      final Branch(:yes, :no) = end;
      final back = returns(yes) ? yes : no;
      if (returns(yes) == returns(no) ||
          back.block == blocks.first.id ||
          steps.containsKey(back.block) ||
          !_moves(back)) {
        return block;
      }
      final step = BlockId(_nextBlock++);
      blockParameters[step] = const [];
      steps[back.block] = BasicBlock(step, const [], const [], Jump(back));
      return BasicBlock(
        block.id,
        block.parameters,
        block.definitions,
        end.mapEdges((e) => e == back ? Edge(step) : e),
      );
    }

    final returned = blocks.map(returning).toList();
    return [
      for (final b in returned) ...[?steps[b.id], b],
    ];
  }

  /// The moves that several edges into a block need as a block of their own, so
  /// that the function holds them once. It stands where one of those edges falls
  /// through, or else behind a block that has one, and the others lead there.
  List<BasicBlock<WordOp>> _movesOnce(List<BasicBlock<WordOp>> blocks) {
    final into = BlockTable<List<(int, Edge)>>(_nextBlock);
    for (final (i, b) in blocks.indexed) {
      for (final e in b.end.edges) {
        if (e.arguments.isNotEmpty) (into[e.block] ??= []).add((i, e));
      }
    }
    bool same(List<Move> a, List<Move> b) =>
        a.length == b.length && a.indexed.every((m) => m.$2 == b[m.$1]);
    final after = <int, BasicBlock<WordOp>>{}, led = <(int, Edge), Edge>{};
    bool hosts(int at, Edge edge) =>
        !after.containsKey(at) &&
        blocks[at].end.edges.every((e) => identical(e, edge) || !_moves(e));
    for (final b in blocks) {
      final ways = into[b.id] ?? const <(int, Edge)>[];
      if (ways.length < 2) continue;
      final groups = <(List<Move>, List<(int, Edge)>)>[];
      for (final way in ways) {
        final moves = edgeMoves(way.$2);
        if (moves.isEmpty) continue;
        final group = groups.where((g) => same(g.$1, moves)).firstOrNull;
        group == null ? groups.add((moves, [way])) : group.$2.add(way);
      }
      for (final (_, group) in groups) {
        if (group.length < 2) continue;
        final falls = group
            .where((w) => blocks.elementAtOrNull(w.$1 + 1)?.id == b.id)
            .firstOrNull;
        final host = falls ?? group.where((w) => hosts(w.$1, w.$2)).firstOrNull;
        if (host == null) continue;
        final (at, edge) = host;
        final cold = blocks[at].cold;
        final once = BlockId(_nextBlock++);
        blockParameters[once] = const [];
        after[at] = BasicBlock(
          once,
          const [],
          const [],
          Jump(edge),
          cold: cold,
        );
        // Without anything else that one only leads on, also from before it. A
        // handler regains the stack first.
        final only =
            falls != null &&
            blocks[at].end is Jump &&
            !caught.contains(blocks[at].id) &&
            !blocks[at].definitions.any((d) => needed(d.$1, d.$2));
        for (final (from, e) in group) {
          if (falls != null ||
              from == at ||
              blocks[from].end is Branch && blocks[from].cold == cold) {
            led[(from, e)] = Edge(
              only && from == at - 1 ? blocks[at].id : once,
            );
          }
        }
      }
    }
    if (after.isEmpty) return blocks;
    return [
      for (final (i, b) in blocks.indexed) ...[
        b.changed(end: b.end.mapEdges((e) => led[(i, e)] ?? e)),
        ?after[i],
      ],
    ];
  }

  bool _moves(Edge edge) {
    final parameters = blockParameters[edge.block]!;
    return edge.arguments.indexed.any(
      (a) =>
          uses(parameters[a.$1]) != 0 &&
          locations[a.$2] != locations[parameters[a.$1]],
    );
  }

  /// Brings the test of a loop behind the block that jumps back to it, so that
  /// a trip takes one branch. What the test falls through to on its way out goes
  /// along. The way in then needs a jump. A loop within another one is worth
  /// that if every trip takes the jump back. Any other loop only comes in this
  /// order where the function has no more jumps for it.
  List<BasicBlock<WordOp>> _testsLast(
    List<BasicBlock<WordOp>> blocks, {
    BlockId? fixed,
  }) {
    final numbered = NumberedBlocks(blocks);
    if (!numbered.leadBack) return blocks;
    final tree = Dominators.of(numbered);
    if (tree.loops.isEmpty) return blocks;
    final byId = {for (final b in blocks) b.id: b};
    final before = <BlockId, BasicBlock<WordOp>>{};
    final after = <BlockId, BasicBlock<WordOp>>{};
    void link(BasicBlock<WordOp> b, BasicBlock<WordOp>? next) {
      if (next == null) {
        after.remove(b.id);
      } else {
        after[b.id] = next;
        before[next.id] = b;
      }
    }

    for (final (i, b) in blocks.skip(1).indexed) {
      link(blocks[i], b);
    }
    bool falls(BasicBlock<WordOp> b, BasicBlock<WordOp>? next) =>
        b.end.edges.any((e) => e.block == next?.id);
    bool jumps(BasicBlock<WordOp> b, BasicBlock<WordOp>? next) =>
        b.end.edges.isNotEmpty && !falls(b, next);
    final loops = _usualLoops(blocks, tree);
    // From the inside, so that an outer test can follow an inner one.
    for (final MapEntry(key: header, value: loop) in loops.reversed) {
      final test = byId[header]!, way = before[header];
      final returns = loop.where((id) => falls(byId[id]!, test)).length;
      final more = returns == 1 && tree.around(header).length > 1 ? 1 : 0;
      if (way == null || test.cold || header == fixed) continue;
      for (final id in loop) {
        final step = byId[id]!, rest = after[id];
        if (step.cold || rest == test || !falls(step, test)) continue;
        var last = test;
        for (
          var next = after[last.id];
          next != null && next.id != fixed && falls(last, next);
          next = after[last.id]
        ) {
          last = loop.contains(next.id) ? test : next;
          if (last == test) break;
        }
        if (last == step) continue;
        final next = after[last.id];
        final old = [
          if (jumps(way, test)) way,
          if (jumps(last, next)) last,
          if (jumps(step, rest)) step,
        ];
        final now = [
          if (jumps(way, next)) way,
          if (jumps(last, rest)) last,
          if (jumps(step, test)) step,
        ];
        int inside(List<BasicBlock<WordOp>> jumping) => jumping
            .where((b) => loop.contains(b.id) && loop.contains(_jump(b.end)))
            .length;
        if (now.length > old.length + more || inside(now) >= inside(old)) {
          continue;
        }
        link(way, next);
        link(step, test);
        link(last, rest);
        break;
      }
    }
    return [
      for (BasicBlock<WordOp>? b = blocks.first; b != null; b = after[b.id]) b,
    ];
  }

  /// Where the jump goes that ends a block which falls through to nothing.
  BlockId _jump(Transfer end) => switch (end) {
    Branch(:final yes, :final no) when !prefersOther(yes, no, null) => no.block,
    _ => end.edges.first.block,
  };
}

// Keep a back edge and the following test together. Each selected group
// replaces its members at a single position. Groups never overlap.
List<BasicBlock<WordOp>> _loopOrder(List<BasicBlock<WordOp>> blocks) {
  if (blocks.length < 4 || !NumberedBlocks(blocks).leadBack) return blocks;
  final at = {for (final (i, b) in blocks.indexed) b.id: i};
  // What a branch reaches from anywhere but the block before it.
  final resumes = {
    for (final (i, b) in blocks.indexed)
      if (b.end is Branch)
        for (final e in b.end.edges)
          if (at[e.block] != i + 1) e.block,
  };
  final groups = <BlockId, List<BasicBlock<WordOp>>>{};
  final placed = <BlockId>{}, away = <BlockId>{};
  // From the end, so that a loop knows whether the outer one takes its exit
  // away. The test then falls through to the step just as well.
  for (var i = blocks.length - 2; i > 1; i--) {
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
      if (!(end.yes.block == next.id && end.no.block == exit ||
              end.no.block == next.id && end.yes.block == exit) ||
          away.contains(exit)) {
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
        final resumed = resumes.contains(step.id);
        groups[resumed ? test.id : step.id] = [step, test];
        if (resumed) away.add(step.id);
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

bool _leads(BasicBlock<WordOp> from, BasicBlock<WordOp> to) {
  for (final e in from.end.edges) {
    if (e.block == to.id) return true;
  }
  return false;
}

/// Brings what a block leads to right behind it where nothing else falls into
/// it, together with all that falls through from there. Every move saves one
/// jump. A loop takes in no block from outside, and a path that runs none
/// that rarely does. What only leaves the loops goes behind them, as most trips
/// stay.
List<BasicBlock<WordOp>> _fallThrough(
  List<BasicBlock<WordOp>> blocks, {
  BlockId? fixed,
}) {
  var kept = 1;
  while (kept < blocks.length &&
      (blocks[kept - 1].end.edges.isEmpty ||
          _leads(blocks[kept - 1], blocks[kept]))) {
    kept++;
  }
  final byId = NumberedBlocks(blocks), hasLoop = byId.leadBack;
  if (kept == blocks.length && !hasLoop) return blocks;
  late final tree = Dominators.of(byId);
  int depth(BasicBlock<WordOp> b) => tree.around(b.id).length;
  // Whether [next] is a way out of a loop that [b] mostly stays in.
  bool leaves(BasicBlock<WordOp> b, BasicBlock<WordOp> next) =>
      hasLoop && !b.cold && b.end is Branch && depth(next) == 0 && depth(b) > 0;
  // By number, what stands before and after each block.
  final before = List<BasicBlock<WordOp>?>.filled(byId.limit, null);
  final after = List<BasicBlock<WordOp>?>.filled(byId.limit, null);
  void link(BasicBlock<WordOp> b, BasicBlock<WordOp>? next) {
    after[b.id.index] = next;
    if (next != null) before[next.id.index] = b;
  }

  for (var i = 1; i < blocks.length; i++) {
    link(blocks[i - 1], blocks[i]);
  }
  final order = <BasicBlock<WordOp>>[], placed = Uint8List(byId.limit);
  for (BasicBlock<WordOp>? b = blocks.first, next; b != null; b = next) {
    order.add(b);
    placed[b.id.index] = 1;
    next = after[b.id.index];
    if (next == null || _leads(b, next) && !leaves(b, next)) continue;
    final last = b;
    final runs = {
      for (final edge in b.end.edges)
        if (byId[edge.block]! case final to
            when placed[to.id.index] == 0 &&
                to.id != fixed &&
                to.cold == last.cold &&
                (last.end is Jump || depth(to) >= depth(last)) &&
                !_leads(before[to.id.index]!, to))
          to,
    };
    if (runs.isEmpty) continue;
    final deepest = runs.map(depth).reduce(max);
    runs.removeWhere((to) => depth(to) < deepest);
    var first = next;
    if (runs.length == 1) {
      first = runs.single;
    } else {
      while (!runs.contains(first)) {
        first = after[first.id.index]!;
      }
    }
    var end = first;
    for (
      var to = after[end.id.index];
      to != null && to.id != fixed && _leads(end, to);
      to = after[end.id.index]
    ) {
      end = to;
    }
    link(before[first.id.index]!, after[end.id.index]);
    link(end, next);
    link(b, first);
    next = first;
  }
  return order;
}

/// The first and last position in [blocks] of each loop around no other.
/// Blocks that rarely run are not part of it.
Iterable<(int, int)> innerLoops(List<BasicBlock<WordOp>> blocks) sync* {
  final numbered = NumberedBlocks(blocks);
  if (!numbered.leadBack) return;
  final at = {for (final (i, b) in blocks.indexed) b.id: i};
  final loops = Dominators.of(numbered).loops;
  for (final MapEntry(key: header, value: body) in loops.entries) {
    if (body.any((id) => id != header && loops.containsKey(id))) continue;
    final places = [
      for (final id in body)
        if (!blocks[at[id]!].cold) at[id]!,
    ]..sort();
    if (places.isNotEmpty) yield (places.first, places.last);
  }
}

/// The loops without the blocks that lead back only through a rare one, which
/// are ways out for most trips.
List<MapEntry<BlockId, Set<BlockId>>> _usualLoops(
  List<BasicBlock<WordOp>> blocks,
  Dominators<WordOp> tree,
) {
  final ways = <BlockId, List<BlockId>>{};
  for (final b in blocks.where((b) => !b.cold)) {
    for (final e in b.end.edges) {
      (ways[e.block] ??= []).add(b.id);
    }
  }
  Set<BlockId> usual(BlockId header, Set<BlockId> loop) {
    final found = {header}, pending = [header];
    while (pending.isNotEmpty) {
      for (final id in ways[pending.removeLast()] ?? const <BlockId>[]) {
        if (loop.contains(id) && found.add(id)) pending.add(id);
      }
    }
    return found;
  }

  return [
    for (final MapEntry(:key, :value) in tree.loops.entries)
      MapEntry(key, usual(key, value)),
  ];
}
