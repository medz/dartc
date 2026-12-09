part of '../dartc_optimize.dart';

/// Replace reads of a local cell with its last stored value when every use is
/// in the allocating block and no instruction observes or publishes its address.
MirFunction _promoteCells(MirFunction body, Map<ValueId, BlockId> cells) {
  final writes = <(ValueId, int), ValueId>{};
  for (final block in body.blocks) {
    for (final (_, op) in block.definitions) {
      switch (op) {
        case ReadCell(:final area, :final slot):
          if (cells[area] != block.id || !writes.containsKey((area, slot))) {
            cells.remove(area);
          }
        case WriteCell(:final area, :final slot, :final value):
          cells.remove(value);
          if (cells[area] == block.id) {
            writes[(area, slot)] = value;
          } else {
            cells.remove(area);
          }
        default:
          for (final input in mirInputs(op)) {
            cells.remove(input);
          }
      }
    }
    switch (block.end) {
      case Return(:final value):
        cells.remove(value);
      case Branch(:final condition):
        cells.remove(condition);
      default:
        break;
    }
    for (final e in block.end.edges) {
      for (final v in e.arguments) {
        cells.remove(v);
      }
    }
  }
  if (cells.isEmpty) return body;
  writes.clear();
  final aliases = <ValueId, ValueId>{};
  for (final block in body.blocks) {
    for (final (id, op) in block.definitions) {
      switch (op) {
        case ReadCell(:final area, :final slot) when cells.containsKey(area):
          aliases[id] = writes[(area, slot)]!;
        case WriteCell(:final area, :final slot, :final value)
            when cells.containsKey(area):
          writes[(area, slot)] = value;
          aliases[id] = value;
        default:
          break;
      }
    }
  }
  ValueId use(ValueId id) {
    var source = id;
    for (var next = aliases[source]; next != null; next = aliases[source]) {
      source = next;
    }
    if (id == source) return source;
    for (var next = aliases[id]!; next != source; next = aliases[id]!) {
      aliases[id] = source;
      id = next;
    }
    return source;
  }

  return body.withBlocks([
    for (final b in body.blocks)
      BasicBlock(b.id, b.parameters, [
        for (final (id, op) in b.definitions)
          if (!cells.containsKey(id) && !aliases.containsKey(id))
            (id, mapMirInputs(op, use)),
      ], mapTransfer(b.end, use, (id) => id)),
  ]);
}
