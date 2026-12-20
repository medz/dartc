part of '../dartc_optimize.dart';

/// A String never changes, so one read of its length serves every block
/// that read dominates. A loop's header runs whenever the loop is entered,
/// so what it reads of a String from outside can move before the loop.
MirFunction _shareLengths(MirFunction body) {
  if (!body.blocks.any((b) => b.definitions.any((d) => d.$2 is StringLength))) {
    return body;
  }
  final dominators = Dominators(body.blocks);
  final entered = _enterHeaders(body, dominators);
  final reads = <(ValueId, int), List<(BlockId, ValueId)>>{};
  final aliases = <ValueId, ValueId>{};
  // A dominator can follow the blocks it dominates in the list.
  for (final b in entered.blocks) {
    for (final (id, op) in b.definitions) {
      if (op case StringLength(:final value, :final wideTag)) {
        (reads[(value, wideTag)] ??= []).add((b.id, id));
      }
    }
  }
  for (final same in reads.values) {
    for (final (i, (block, id)) in same.indexed) {
      for (final (j, (above, first)) in same.indexed) {
        if (above == block ? j < i : dominators.dominates(above, block)) {
          aliases[id] = first;
          break;
        }
      }
    }
  }
  final shared = identical(entered, body) && aliases.isEmpty
      ? body
      : _substitute(entered, const {}, entered.valueLimit, aliases: aliases);
  return _simplifyIndexChecks(shared);
}

/// Inner headers come first, so a read can leave every loop around it.
MirFunction _enterHeaders(MirFunction body, Dominators<MirOp> dominators) {
  final graph = _LoopGraph(body);
  final homes = <ValueId, BlockId>{
    for (final b in body.blocks) ...{
      for (final p in b.parameters) p: b.id,
      for (final (id, _) in b.definitions) id: b.id,
    },
  };
  final definitions = {for (final b in body.blocks) b.id: b.definitions};
  var changed = false;
  for (final header in body.blocks.toList().reversed) {
    final sources = graph.incoming[header.id] ?? const [];
    final outside = [
      for (final b in sources)
        if (!dominators.dominates(header.id, b.id)) b,
    ];
    if (outside.length == sources.length || outside.length != 1) continue;
    final before = outside.single;
    if (before.end is! Jump) continue;
    bool leaves((ValueId, MirOp) d) => switch (d.$2) {
      StringLength(:final value) => homes[value] != header.id,
      _ => false,
    };
    final own = definitions[header.id]!, moving = own.where(leaves).toList();
    if (moving.isEmpty) continue;
    changed = true;
    definitions[before.id] = [...definitions[before.id]!, ...moving];
    definitions[header.id] = own.where((d) => !leaves(d)).toList();
  }
  if (!changed) return body;
  return body.withBlocks([
    for (final b in body.blocks)
      BasicBlock(b.id, b.parameters, definitions[b.id]!, b.end, cold: b.cold),
  ]);
}
