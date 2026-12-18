part of '../dartc_optimize.dart';

/// Follows a pure path whose edge arguments determine every branch and its
/// returned integer. Revisiting a block ends the proof, including on loops.
int? _constantReturn(
  Edge edge,
  Map<BlockId, BasicBlock<MirOp>> blocks,
  Map<ValueId, int> literals,
) {
  final values = <ValueId, int>{};
  int? read(ValueId id) => values[id] ?? literals[id];
  final visited = <BlockId>{};
  while (visited.add(edge.block)) {
    final block = blocks[edge.block]!;
    final args = edge.arguments.map(read).toList();
    for (final (i, p) in block.parameters.indexed) {
      if (args[i] case final n?) values[p] = n;
    }
    for (final (id, op) in block.definitions) {
      switch (op) {
        case IntLiteral():
          break;
        case WordEquals(:final left, :final right):
          final a = read(left), b = read(right);
          if (a == null || b == null) return null;
          values[id] = a == b ? 1 : 0;
        default:
          return null;
      }
    }
    switch (block.end) {
      case Return(:final value):
        return read(value);
      case Jump(edge: final next):
        edge = next;
      case Branch(:final condition, :final yes, :final no):
        final test = read(condition);
        if (test == null) return null;
        edge = test == 0 ? no : yes;
    }
  }
  return null;
}

/// A comparison already produces the canonical 0 or 1. Its two continuations
/// may return that same bit after testing constants carried through joins.
MirFunction _foldBooleanReturns(MirFunction body) {
  if (!body.blocks.any((b) => b.end is Branch)) return body;
  final bits = <ValueId>{}, literals = <ValueId, int>{};
  for (final b in body.blocks) {
    for (final (id, op) in b.definitions) {
      if (op is WordEquals || op is IntLess || op is IsNull) bits.add(id);
      if (op is IntLiteral) literals[id] = op.value;
    }
  }
  final blocks = {for (final b in body.blocks) b.id: b};
  late final ops = body.indexDefinitions();
  final changes = <BlockId, BasicBlock<MirOp>>{};
  for (final block in body.blocks) {
    if (block.end case Branch(:final condition, :final yes, :final no)
        when bits.contains(condition)) {
      if (_constantReturn(yes, blocks, literals) == 1 &&
          _constantReturn(no, blocks, literals) == 0) {
        changes[block.id] = BasicBlock(
          block.id,
          block.parameters,
          block.definitions,
          Return(condition),
          cold: block.cold,
        );
      } else if (ops[condition] case WordEquals(:final left, :final right)
          when bits.contains(left) && literals[right] == 0) {
        // A negated comparison can branch directly on its flags.
        changes[block.id] = BasicBlock(
          block.id,
          block.parameters,
          block.definitions,
          Branch(left, no, yes),
          cold: block.cold,
        );
      }
    }
  }
  return changes.isEmpty
      ? body
      : body.withBlocks(
          pruneUnusedTests(
            _reachable([for (final b in body.blocks) changes[b.id] ?? b])
                .toList(),
          ),
        );
}
