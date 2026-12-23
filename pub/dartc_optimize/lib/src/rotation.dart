part of '../dartc_optimize.dart';

/// Tests a loop that writes elements once before it where its first block
/// reads fields that the loop never changes. What every trip reads then moves
/// to the way in, which a loop without a trip does not take.
MirFunction _testAhead(MirFunction body) {
  if (body.blocks.length < 3) return body;
  var f = body;
  for (final header in body.dominators.loops.keys) {
    f = _tested(f, header) ?? f;
  }
  return identical(f, body) ? body : _shareReads(f);
}

MirFunction? _tested(MirFunction f, BlockId id) {
  final loops = _Loops(_LoopGraph(f), f.dominators);
  final graph = loops.graph, inside = loops.blocks(id);
  final header = graph.blocks[id]!, end = header.end;
  final before = loops.entering(id).singleOrNull;
  if (end is! Branch ||
      before == null ||
      before.end is! Jump ||
      !header.definitions.every((d) => _onlyTests(d.$2)) ||
      !inside.any((b) => graph.blocks[b]!.definitions.any(_writesElement)) ||
      !inside.every((b) => b == id || _isShort(loops, b))) {
    return null;
  }
  final (stay, leave) = inside.contains(end.yes.block)
      ? (end.yes, end.no)
      : (end.no, end.yes);
  if (inside.contains(leave.block) ||
      stay.arguments.isNotEmpty ||
      graph.incoming[stay.block]!.length != 1 ||
      !_readsFixed(loops, id, graph.blocks[stay.block]!)) {
    return null;
  }
  var next = f.withCopies(id, stay.block);
  final lone =
      leave.arguments.isEmpty && graph.incoming[leave.block]!.length == 1;
  if (lone) next = next.withCopies(id, leave.block);
  final test = next.blockTable[id]!;
  if (next.readsPast(test, stay.block) || next.readsPast(test, leave.block)) {
    return null;
  }
  final last = f.blocks.lastWhere((b) => inside.contains(b.id)).id;
  return _withTest(next, before.id, test, stay.block, last);
}

/// Whether [block] heads no loop and calls nothing, so that registers can
/// keep what moves out.
bool _isShort(_Loops loops, BlockId block) =>
    loops.blocks(block).isEmpty &&
    !loops.graph.blocks[block]!.definitions.any(
      (d) => d.$2.effects.calls || d.$2.effects.collects,
    );

bool _writesElement((ValueId, MirOp) definition) =>
    definition.$2 is WriteSpan || definition.$2 is WriteElement;

bool _onlyTests(MirOp op) =>
    op is IntLiteral ||
    op is NullLiteral ||
    op is IsNull ||
    op is WordEquals ||
    op is IntLess ||
    op is IntBelow;

/// Whether [first] reads a field from an object that was there before the
/// loop at [header], which never changes it.
bool _readsFixed(_Loops loops, BlockId header, BasicBlock<MirOp> first) =>
    first.definitions.any(
      (d) => switch (_readPlace(d.$2)) {
        final place? when place.index == null =>
          !loops.blocks(header).contains(loops._places[place.owner]!.$1) &&
              loops.changes(header).keeps(place),
        _ => false,
      },
    );

/// Puts a copy of [test] at the end of [before], which enters its loop, and
/// a block between that and [stay]. The test itself now ends a trip, so it
/// comes behind the [last] block of the loop.
MirFunction _withTest(
  MirFunction f,
  BlockId before,
  BasicBlock<MirOp> test,
  BlockId stay,
  BlockId last,
) {
  var next = f.valueLimit;
  final entry = BlockId(f.blockLimit), way = f.blockTable[before]!;
  final own = Map.fromIterables(
    test.parameters,
    way.end.edges.single.arguments,
  );
  ValueId use(ValueId v) => own[v] ?? v;
  final copied = <(ValueId, MirOp)>[];
  for (final (v, op) in test.definitions) {
    final copy = op.withInputs(use);
    copied.add((own[v] = ValueId(next++), copy));
  }
  final end = mapTransfer(test.end, use);
  final first = end.edges.firstWhere((e) => e.block == stay);
  final tested = way.changed(
    definitions: way.definitions.followedBy(copied),
    end: end.mapEdges((e) => e.block == stay ? Edge(entry) : e),
  );
  return f.withBlocks([
    for (final b in f.blocks)
      if (b.id == before) ...[
        tested,
        BasicBlock(entry, const [], const [], Jump(first)),
      ] else if (b.id != test.id) ...[
        b,
        if (b.id == last) test,
      ],
  ]);
}
