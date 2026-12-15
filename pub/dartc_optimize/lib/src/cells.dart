part of '../dartc_optimize.dart';

void _excludeEscapes(Transfer end, Map<ValueId, BlockId> cells) {
  switch (end) {
    case Return(:final value):
      cells.remove(value);
    case Branch(:final condition):
      cells.remove(condition);
    default:
      break;
  }
  for (final edge in end.edges) {
    for (final value in edge.arguments) {
      cells.remove(value);
    }
  }
}

/// Replace reads with the last store when every access is in the allocating
/// block and no instruction observes the address. A private scalar product
/// has no registration or reachable reference for KeepAlive to protect.
MirFunction _promoteCells(MirFunction body, Map<ValueId, BlockId> cells) {
  final writes = <(ValueId, int), ValueId>{};
  final candidates = <(ValueId, ValueId, ValueId)>[];
  for (final block in body.blocks) {
    for (final (id, op) in block.definitions) {
      switch (op) {
        case ReadCell(:final area, :final slot) ||
            ReadField(
              receiver: final area,
              field: final slot,
              reference: false,
            ):
          final value = writes[(area, slot)];
          if (cells[area] == block.id && value != null) {
            candidates.add((area, id, value));
          } else {
            cells.remove(area);
          }
        case WriteCell(:final area, :final slot, :final value) ||
            WriteField(
              receiver: final area,
              field: final slot,
              reference: false,
              :final value,
            ):
          cells.remove(value);
          if (cells[area] == block.id) {
            writes[(area, slot)] = value;
          } else {
            cells.remove(area);
          }
        case KeepAlive():
          break;
        default:
          for (final input in mirInputs(op)) {
            cells.remove(input);
          }
      }
    }
    _excludeEscapes(block.end, cells);
  }
  if (cells.isEmpty) return body;
  final aliases = {
    for (final (area, id, value) in candidates)
      if (cells.containsKey(area)) id: value,
  };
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
          if (!cells.containsKey(id) &&
              !aliases.containsKey(id) &&
              !cells.containsKey(switch (op) {
                WriteCell(:final area) => area,
                WriteField(:final receiver) => receiver,
                KeepAlive(:final value) => value,
                _ => null,
              }))
            (id, mapMirInputs(op, use)),
      ], mapTransfer(b.end, use, (id) => id)),
  ]);
}
