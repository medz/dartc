part of '../dartc_optimize.dart';

/// Reads each place once while nothing can change it. A String never
/// changes, so one read of its length serves every block it dominates.
MirFunction _shareReads(MirFunction body) {
  if (!body.blocks.any(
    (b) => b.definitions.any(
      (d) => d.$2 is StringLength || _readPlace(d.$2) != null,
    ),
  )) {
    return body;
  }
  final dominators = Dominators(body.blocks);
  final known = _KnownReads(_enterHeaders(body, dominators));
  final entered = known.body;
  final reads = <(ValueId, int), List<(BlockId, ValueId)>>{};
  final aliases = known.aliases;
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

/// A loop's header runs whenever the loop is entered. What it reads from
/// outside can move before the loop if the loop never changes it. An object
/// with one field also has all the fields before it, so another block's read
/// can follow. Inner headers come first and a read can leave every loop.
MirFunction _enterHeaders(MirFunction body, Dominators<MirOp> dominators) {
  final loops = _Loops(_LoopGraph(body), dominators);
  final homes = <ValueId, BlockId>{
    for (final b in body.blocks) ...{
      for (final p in b.parameters) p: b.id,
      for (final (id, _) in b.definitions) id: b.id,
    },
  };
  final definitions = {for (final b in body.blocks) b.id: b.definitions};
  var changed = false;
  for (final header in dominators.order.reversed) {
    final inside = loops.blocks(header);
    if (inside.isEmpty) continue;
    final before = loops.entering(header).singleOrNull;
    if (before == null || before.end is! Jump) continue;
    final last = <ValueId, int>{};
    for (final (_, op) in definitions[header]!) {
      if (op case ReadField(:final receiver, :final field)) {
        last[receiver] = max(field, last[receiver] ?? 0);
      }
    }
    bool leaves(BlockId block, MirOp op) {
      if (op case StringLength(:final value)) {
        return block == header && !inside.contains(homes[value]);
      }
      final place = _readPlace(op);
      if (place == null || place.index != null) return false;
      final known = last[place.owner];
      return known != null &&
          (place.field ?? 0) <= known &&
          !inside.contains(homes[place.owner]) &&
          loops.changes(header).keeps(place);
    }

    for (final block in dominators.order.where(inside.contains)) {
      final own = definitions[block]!;
      final moving = own.where((d) => leaves(block, d.$2)).toList();
      if (moving.isEmpty) continue;
      changed = true;
      definitions[before.id] = [...definitions[before.id]!, ...moving];
      definitions[block] = own.where((d) => !leaves(block, d.$2)).toList();
      for (final (id, _) in moving) {
        homes[id] = before.id;
      }
    }
  }
  if (!changed) return body;
  return body.withBlocks([
    for (final b in body.blocks)
      BasicBlock(b.id, b.parameters, definitions[b.id]!, b.end, cold: b.cold),
  ]);
}
