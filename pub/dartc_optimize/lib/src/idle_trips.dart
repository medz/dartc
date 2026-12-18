part of '../dartc_optimize.dart';

/// A trip of a counted loop that changes nothing but its count leaves the
/// next trip the same, and so every later one: the loop can exit at once.
/// The count `i` runs by one to a bound `n` the loop does not define, so
/// the loop ends, and nothing after the loop reads `i`. A trip changes
/// nothing when it reaches the latch with the header's values through
/// blocks that only compute and branch on values independent of `i`, each
/// entered from the one before. That edge exits instead. A latch left with
/// one predecessor joins it, so the back edge carries what its trip made.
/// Each rewrite removes an edge into a latch, so the search ends.
MirFunction exitIdleTrips(MirFunction f) {
  final graph = _LoopGraph(f);
  for (final latch in f.blocks) {
    if (_idleTrip(graph, latch) case final idle?) {
      return exitIdleTrips(_exitIdle(f, graph, latch, idle));
    }
  }
  return f;
}

typedef _IdleTrip = ({BasicBlock<MirOp> from, Edge exit});

_IdleTrip? _idleTrip(_LoopGraph graph, BasicBlock<MirOp> latch) {
  final ops = graph.ops;
  if (latch.end case Jump(edge: Edge(block: final h, arguments: final back))) {
    final header = graph.blocks[h]!;
    // The header and the step decide first; only then is the loop walked.
    if (header.end case Branch(:final condition, :final no)
        when ops[condition] is IntLess) {
      final IntLess(left: i, right: n) = ops[condition] as IntLess;
      final at = header.parameters.indexOf(i);
      if (at < 0 || header.parameters.contains(n)) return null;
      final step = back[at];
      if (!latch.definitions.any(
        (d) =>
            d.$1 == step &&
            d.$2 is IntAdd &&
            (d.$2 as IntAdd).left == i &&
            _isOne(ops[(d.$2 as IntAdd).right]),
      )) {
        return null;
      }
      final loop = _naturalLoop(graph, header.id, latch.id);
      if (loop.contains(no.block) || _definedIn(graph, loop, n)) return null;
      final counted = _dependents(graph, loop, i);
      if (_readOutside(graph, loop, counted) ||
          no.arguments.any(counted.contains) ||
          !header.definitions.every((d) => _idleOp(d.$2)) ||
          !latch.definitions.every((d) => _idleOp(d.$2))) {
        return null;
      }
      for (final from in graph.incoming[latch.id] ?? const []) {
        if (!loop.contains(from.id) || from.id == latch.id) continue;
        final edge = from.end.edges.firstWhere((e) => e.block == latch.id);
        ValueId arrived(ValueId v) {
          final k = latch.parameters.indexOf(v);
          return k < 0 ? v : edge.arguments[k];
        }

        final unchanged = [
          for (final (j, v) in back.indexed)
            if (j != at) arrived(v) == header.parameters[j],
        ].every((same) => same);
        if (unchanged && _idlePath(graph, loop, header.id, from, counted)) {
          return (from: from, exit: no);
        }
      }
    }
  }
  return null;
}

/// The path from the header reaches [from] through blocks entered only
/// from the one before, computing without effects, and its branches do
/// not depend on the count.
bool _idlePath(
  _LoopGraph graph,
  Set<BlockId> loop,
  BlockId header,
  BasicBlock<MirOp> from,
  Set<ValueId> counted,
) {
  var block = from;
  while (block.id != header) {
    if (!loop.contains(block.id) ||
        !block.definitions.every((d) => _idleOp(d.$2))) {
      return false;
    }
    if (block.end case Branch(:final condition)
        when counted.contains(condition)) {
      return false;
    }
    final entries = graph.incoming[block.id] ?? const [];
    if (entries.length != 1) return false;
    block = entries.single;
  }
  return true;
}

bool _idleOp(MirOp op) =>
    op is IntLiteral ||
    op is NullLiteral ||
    op is IsNull ||
    op is WordEquals ||
    op is IntLess ||
    op is IntAdd ||
    op is IntSubtract ||
    op is IntMultiply ||
    op is IntAnd ||
    op is IntShiftLeft;

bool _isOne(MirOp? op) => op is IntLiteral && op.value == 1;

/// The blocks that reach [latch] without passing through [header].
Set<BlockId> _naturalLoop(_LoopGraph graph, BlockId header, BlockId latch) {
  final loop = {header, latch};
  final pending = [latch];
  while (pending.isNotEmpty) {
    final b = pending.removeLast();
    if (b == header) continue;
    for (final p in graph.incoming[b] ?? const <BasicBlock<MirOp>>[]) {
      if (loop.add(p.id)) pending.add(p.id);
    }
  }
  return loop;
}

bool _definedIn(_LoopGraph graph, Set<BlockId> loop, ValueId v) => loop.any(
  (b) =>
      graph.blocks[b]!.parameters.contains(v) ||
      graph.blocks[b]!.definitions.any((d) => d.$1 == v),
);

/// The values in [loop] computed from [i], through definitions and edges.
Set<ValueId> _dependents(_LoopGraph graph, Set<BlockId> loop, ValueId i) {
  final found = {i};
  var grown = true;
  while (grown) {
    grown = false;
    for (final b in loop.map((id) => graph.blocks[id]!)) {
      for (final (id, op) in b.definitions) {
        if (mirInputs(op).any(found.contains)) grown |= found.add(id);
      }
      for (final e in b.end.edges) {
        if (!loop.contains(e.block)) continue;
        final parameters = graph.blocks[e.block]!.parameters;
        for (final (k, a) in e.arguments.indexed) {
          if (found.contains(a)) grown |= found.add(parameters[k]);
        }
      }
    }
  }
  return found;
}

bool _readOutside(_LoopGraph graph, Set<BlockId> loop, Set<ValueId> values) {
  for (final b in graph.body.blocks) {
    if (loop.contains(b.id)) continue;
    final read = [
      for (final (_, op) in b.definitions) ...mirInputs(op),
      for (final e in b.end.edges) ...e.arguments,
      if (b.end case Branch(:final condition)) condition,
      if (b.end case Return(:final value)) value,
    ];
    if (read.any(values.contains)) return true;
  }
  return false;
}

MirFunction _exitIdle(
  MirFunction f,
  _LoopGraph graph,
  BasicBlock<MirOp> latch,
  _IdleTrip idle,
) {
  Transfer exiting(Transfer end) => switch (end) {
    Branch(:final condition, :final yes, :final no) =>
      yes.block == latch.id
          ? Branch(condition, idle.exit, no)
          : Branch(condition, yes, idle.exit),
    _ => Jump(idle.exit),
  };
  // Only the idle edge leaves; another edge from the same block stays.
  final remaining = [...graph.incoming[latch.id]!]..remove(idle.from);
  final joined = remaining.length == 1 && remaining.single.end is Jump
      ? remaining.single
      : null;
  final blocks = <BasicBlock<MirOp>>[];
  for (final b in f.blocks) {
    if (b.id == latch.id && joined != null) continue;
    final end = b.id == idle.from.id ? exiting(b.end) : b.end;
    if (b.id == joined?.id) {
      final arguments = (b.end as Jump).edge.arguments;
      final bound = {
        for (final (k, p) in latch.parameters.indexed) p: arguments[k],
      };
      ValueId use(ValueId v) => bound[v] ?? v;
      blocks.add(
        BasicBlock(
          b.id,
          b.parameters,
          [
            ...b.definitions,
            for (final (id, op) in latch.definitions)
              (id, mapMirInputs(op, use)),
          ],
          mapTransfer(latch.end, use, (id) => id),
          cold: b.cold,
        ),
      );
    } else {
      blocks.add(
        BasicBlock(b.id, b.parameters, b.definitions, end, cold: b.cold),
      );
    }
  }
  return f.withBlocks(blocks);
}
