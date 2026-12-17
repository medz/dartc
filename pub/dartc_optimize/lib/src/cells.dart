part of '../dartc_optimize.dart';

/// Removing private stores before placement can keep their sources off
/// the heap too. Weak fields, registrations and finalizer roots retain
/// their own lifetimes and are never treated as ordinary fields.
MirFunction promotePrivateFields(MirFunction body, Set<int> classes) {
  MirFunction promote(MirFunction f) {
    final fields = {
      for (final b in f.blocks)
        for (final (id, op) in b.definitions)
          if (op is NewInstance && classes.contains(op.classTag)) id: b.id,
    };
    return fields.isEmpty ? f : _promoteCells(f, fields, references: true);
  }

  if (classes.isEmpty) return body;
  final locals = promote(body);
  final joined = _nonNullPaths(locals);
  return identical(joined, locals) ? locals : promote(joined);
}

/// Projection can expose a fresh object behind a nullable field. Remove
/// its impossible failure edge. The sole straight-line continuation can
/// now see the allocation and its stores, even through the old assertion.
MirFunction _nonNullPaths(MirFunction body) {
  if (!body.blocks.any((b) => b.definitions.any((d) => d.$2 is IsNull))) {
    return body;
  }
  final ops = body.indexDefinitions();
  if (!ops.values.whereType<IsNull>().any(
    (op) => ops[op.value] is NewInstance,
  )) {
    return body;
  }
  final values = <ValueId, int>{};
  final blocks = <BasicBlock<MirOp>>[];
  for (final b in body.blocks) {
    final defs = <(ValueId, MirOp)>[];
    for (final (id, op) in b.definitions) {
      final value = switch (op) {
        IntLiteral(:final value) => value,
        IsNull(:final value) when ops[value] is NewInstance => 0,
        WordEquals(:final left, :final right)
            when values.containsKey(left) && values.containsKey(right) =>
          values[left] == values[right] ? 1 : 0,
        _ => null,
      };
      if (value != null) values[id] = value;
      defs.add((id, value == null ? op : IntLiteral(value)));
    }
    var end = b.end;
    if (end case Branch(:final condition, :final yes, :final no)
        when values.containsKey(condition)) {
      end = Jump(values[condition] == 0 ? no : yes);
    }
    blocks.add(BasicBlock(b.id, b.parameters, defs, end, cold: b.cold));
  }
  final live = pruneUnusedTests(_reachable(blocks).toList());
  final parents = _LoopGraph(body).incoming;
  final result = <BasicBlock<MirOp>>[];
  for (final block in live) {
    if (result.lastOrNull?.end case Jump(:final edge)
        when edge.block == block.id &&
            block.parameters.isEmpty &&
            parents[block.id]?.length == 1) {
      final prior = result.removeLast();
      result.add(
        BasicBlock(
          prior.id,
          prior.parameters,
          [...prior.definitions, ...block.definitions],
          block.end,
          cold: prior.cold,
        ),
      );
    } else {
      result.add(block);
    }
  }
  return body.withBlocks(result);
}

/// Replace reads with the last store when every access is in the allocating
/// block and no instruction observes the address. A private scalar product
/// has no registration or reachable reference for KeepAlive to protect.
MirFunction _promoteCells(
  MirFunction body,
  Map<ValueId, BlockId> cells, {
  bool references = false,
}) {
  final writes = <(ValueId, int), ValueId>{};
  final candidates = <(ValueId, ValueId, ValueId)>[];
  for (final block in body.blocks) {
    for (final (id, op) in block.definitions) {
      switch (op) {
        case ReadCell(:final area, :final slot) ||
            ReadField(receiver: final area, field: final slot):
          final value = writes[(area, slot)];
          if (cells[area] == block.id && value != null) {
            candidates.add((area, id, value));
          } else {
            cells.remove(area);
          }
        case WriteCell(:final area, :final slot, :final value) ||
            WriteField(receiver: final area, field: final slot, :final value):
          cells.remove(value);
          if (cells[area] == block.id) {
            writes[(area, slot)] = value;
          } else {
            cells.remove(area);
          }
        case KeepAlive(:final value):
          if (references) cells.remove(value);
        default:
          for (final input in mirInputs(op)) {
            cells.remove(input);
          }
      }
    }
    block.end.inputs.forEach(cells.remove);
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
