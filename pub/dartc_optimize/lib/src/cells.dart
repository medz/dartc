part of '../dartc_optimize.dart';

/// Projection can expose a fresh object behind a nullable field. Remove
/// its impossible failure edge. The sole straight-line continuation can
/// now see the allocation and its stores, even through the old assertion.
MirFunction _nonNullPaths(
  MirFunction body, {
  int? Function(String)? constantTag,
}) {
  bool test(MirOp op) => op is IsNull || op is ValueTag || op is ClassTag;
  if (!body.blocks.any((b) => b.definitions.any((d) => test(d.$2)))) {
    return body;
  }
  final graph = _LoopGraph(body);
  final ops = graph.ops;
  if (constantTag == null &&
      !ops.values.any((op) => op is NewInstance || op is NewByteList)) {
    return body;
  }
  final tags = <ValueId, int?>{}, tagsBeyondNull = <ValueId, int?>{};
  int? tag(ValueId value, {bool nonNull = false}) =>
      (nonNull ? tagsBeyondNull : tags).putIfAbsent(
        value,
        () => _knownTag(graph, value, constantTag, nonNull),
      );
  final values = <ValueId, int>{};
  final aliases = <ValueId, ValueId>{};
  final blocks = <BasicBlock<MirOp>>[];
  for (final b in body.blocks) {
    final checked = _nonNullReceiver(graph, b.id);
    final decided = b.replacing((id, op) {
      final value = switch (op) {
        IntLiteral(:final value) => value,
        ClassTag(:final receiver) => tag(receiver),
        IntMultiply(:final left, :final right) ||
        IntAnd(
          :final left,
          :final right,
        ) when values[left] == 0 || values[right] == 0 => 0,
        IsNull(:final value) when ops[value] is NewInstance => 0,
        ValueTag(:final value) => tag(value, nonNull: value == checked),
        WordEquals(:final left, :final right)
            when values.containsKey(left) && values.containsKey(right) =>
          values[left] == values[right] ? 1 : 0,
        _ => null,
      };
      if (value != null) values[id] = value;
      if (op is IntAdd && values[op.right] == 0) aliases[id] = op.left;
      return value == null || op is IntLiteral ? op : IntLiteral(value);
    });
    blocks.add(switch (b.end) {
      Branch(:final condition, :final yes, :final no)
          when values.containsKey(condition) =>
        decided.changed(end: Jump(values[condition] == 0 ? no : yes)),
      _ => decided,
    });
  }
  final live = pruneScalars(_reachable(blocks));
  // The reads below compare values by name, so each has only one by then.
  final pruned = body.withBlocks(live);
  final joined = _renamed(
    pruned.withBlocks(_joinBlocks(pruned, aliases)),
    aliases,
  );
  final reads = _KnownReads(joined);
  return _renamed(reads.body, reads.aliases);
}

MirFunction _renamed(MirFunction body, Map<ValueId, ValueId> aliases) =>
    aliases.isEmpty
    ? body
    : _substitute(body, const {}, body.valueLimit, aliases: aliases);

/// Forward only private storage. Scalar cells can cross a join if every
/// reaching write supplies the same word. Keep reference fields local.
MirFunction _promoteCells(MirFunction body, Map<ValueId, BlockId> cells) {
  final graph = _LoopGraph(body);
  final flow = _CellWrites(graph);
  final reads = <_CellRead>[];
  for (final block in body.blocks) {
    for (final (id, op) in block.definitions) {
      switch (op) {
        case ReadCell(:final area, :final slot) ||
            ReadField(receiver: final area, field: final slot):
          final owner = cells[area];
          if (owner == null) continue;
          final field = (area, slot);
          final value = flow.writes[block.id]?[field];
          if (owner == block.id ? value == null : op is ReadField) {
            cells.remove(area);
          } else {
            reads.add(_CellRead(id, block.id, field, value));
          }
        case WriteCell(:final area, :final slot, :final value) ||
            WriteField(receiver: final area, field: final slot, :final value):
          cells.remove(value);
          if (op is WriteField && cells[area] != block.id) {
            cells.remove(area);
          } else if (cells.containsKey(area)) {
            (flow.writes[block.id] ??= {})[(area, slot)] = value;
          }
        case KeepAlive():
          break;
        default:
          op.inputs.forEach(cells.remove);
      }
    }
    block.end.inputs.forEach(cells.remove);
  }
  if (cells.isEmpty) return body;

  final aliases = <ValueId, ValueId>{};
  for (final _CellRead(:id, :block, :field, :local) in reads) {
    final owner = cells[field.$1];
    if (owner == null) continue;
    final word = local ?? flow.source(block, field, owner);
    if (word == null) {
      cells.remove(field.$1);
    } else {
      aliases[id] = word;
    }
  }
  if (cells.isEmpty) return body;
  for (final _CellRead(:id, :field) in reads) {
    if (!cells.containsKey(field.$1)) aliases.remove(id);
  }
  return _forwardCells(graph, cells, aliases);
}

/// A read of a field of an area, and what its own block stored there before.
final class _CellRead(
  final ValueId id,
  final BlockId block,
  final _Slot field,
  final ValueId? local,
);

final class _CellWrites(final _LoopGraph graph) {
  final writes = <BlockId, Map<_Slot, ValueId>>{};
  late final entries = <BlockId, Map<_Slot, ValueId>>{};

  // Walk backward to the nearest store on each path. A back edge can
  // reach a store after the read, but never cross the allocation. Each
  // visited entry is cached on success. A conflict retires the whole area.
  ValueId? source(BlockId at, _Slot field, BlockId owner) {
    if (entries[at]?[field] case final word?) return word;
    ValueId? found;
    final pending = [at], seen = {at};
    while (pending.isNotEmpty) {
      final parents = graph.incoming[pending.removeLast()];
      if (parents == null) return null;
      for (final parent in parents) {
        final id = parent.id;
        final word = writes[id]?[field] ?? entries[id]?[field];
        if (word != null) {
          if (found != null && found != word) return null;
          found = word;
        } else if (parent.id == owner) {
          return null;
        } else if (seen.add(parent.id)) {
          pending.add(parent.id);
        }
      }
    }
    if (found == null) return null;
    for (final block in seen) {
      (entries[block] ??= {})[field] = found;
    }
    return found;
  }
}

MirFunction _forwardCells(
  _LoopGraph graph,
  Map<ValueId, BlockId> cells,
  Map<ValueId, ValueId> aliases,
) {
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

  // The allocation dominates every direct access to this private area,
  // even where the read has several incoming edges. An earlier check of
  // the forwarded word must still run, along with all intervening effects.
  bool? checked(BlockId child, ValueId word) {
    var parent = graph.incoming[child]?.singleOrNull;
    while (parent != null && parent.id.index < child.index) {
      if (parent.end case Branch(condition: final test, yes: final pass)
          when use(test) == word) {
        return pass.block == child;
      }
      child = parent.id;
      parent = graph.incoming[child]?.singleOrNull;
    }
    return null;
  }

  Transfer end(BasicBlock<MirOp> b) {
    var transfer = b.end;
    if (transfer case Branch(:final condition, :final yes, :final no)
        when aliases.containsKey(condition)) {
      final word = use(condition);
      var known = checked(b.id, word);
      if (graph.ops[condition] case ReadCell(:final area)) {
        known ??= checked(cells[area]!, word);
      }
      if (known != null) transfer = Jump(known ? yes : no);
    }
    return mapTransfer(transfer, use);
  }

  return graph.body.withBlocks(
    _reachable([
      for (final b in graph.body.blocks)
        b.changed(
          definitions: [
            for (final (id, op) in b.definitions)
              if (!cells.containsKey(id) &&
                  !aliases.containsKey(id) &&
                  !cells.containsKey(switch (op) {
                    WriteCell(:final area) => area,
                    WriteField(:final receiver) => receiver,
                    KeepAlive(:final value) => value,
                    _ => null,
                  }))
                (id, op.withInputs(use)),
          ],
          end: end(b),
        ),
    ]),
  );
}

/// An object whose address never leaves the function is only its fields,
/// which stay in SSA. A read needs the last store on every path to it, back
/// to the object itself, whose fields are null or zero at first. Each (block, slot) enters the backward
/// worklist at most once, including loops.
MirFunction dissolveObjects(MirFunction body, {required int maxValues}) {
  if (!body.blocks.any((b) => b.definitions.any((d) => d.$2 is NewInstance))) {
    return body;
  }
  for (var f = _passFields(body); ;) {
    final locals = _dissolvable(f);
    if (locals.isEmpty) return f;
    final next = _CaptureFlow(
      f,
      locals.keys.toSet(),
      tags: locals,
    ).promote(maxValues);
    if (identical(next, f)) return f;
    // An object that only another one named can follow it.
    f = _passFields(next);
  }
}

/// The new objects, with their class tags, that only field accesses, null
/// checks and tests of the class name.
Map<ValueId, int?> _dissolvable(MirFunction body) {
  final locals = <ValueId, int?>{
    for (final b in body.blocks)
      for (final (id, op) in b.definitions)
        if (op is NewInstance) id: op.classTag,
  };
  if (locals.isEmpty) return locals;
  for (final b in body.blocks) {
    for (final (_, op) in b.definitions) {
      switch (op) {
        case WriteField(:final value):
          locals.remove(value);
        case ClassTag(:final receiver) when locals[receiver] != null:
        case IsNull() || ReadField():
          break;
        default:
          op.inputs.forEach(locals.remove);
      }
    }
    b.end.inputs.forEach(locals.remove);
  }
  return locals;
}

typedef _Slot = (ValueId, int);

/// A field that a block needs from the blocks before it.
final class _Input(final BlockId block, final _Slot field);

final class _CaptureFlow(
  final MirFunction body,
  final Set<ValueId> locals, {
  final Map<ValueId, int?> tags = const {},
}) {
  final stores = <BlockId, Map<_Slot, ValueId>>{};
  final extra = <BlockId, List<(ValueId, MirOp)>>{};
  final incoming = <BlockId, Map<_Slot, ValueId>>{};
  final pending = <_Input>[];
  final aliases = <ValueId, ValueId>{}, known = <ValueId, int>{};
  late final erase = <ValueId>{...locals};
  late var next = body.valueLimit;

  late final predecessors = body.incoming;

  /// What takes the place of each object: its fields that something reads, as
  /// they are before the first store.
  late final fields = () {
    final read = <_Slot, bool>{
      for (final b in body.blocks)
        for (final (_, op) in b.definitions)
          if (op case ReadField(:final receiver, :final field)
              when locals.contains(receiver))
            (receiver, field): op.reference,
    };
    final fields = <ValueId, Map<_Slot, (ValueId, MirOp)>>{};
    for (final MapEntry(key: slot, value: reference) in read.entries) {
      (fields[slot.$1] ??= {})[slot] = (
        ValueId(next++),
        reference ? NullLiteral() : IntLiteral(0),
      );
    }
    return fields;
  }();

  ValueId input(BlockId b, _Slot field) =>
      (incoming[b] ??= {}).putIfAbsent(field, () {
        pending.add(_Input(b, field));
        return ValueId(next++);
      });

  MirFunction promote([int? maxValues]) {
    for (final b in body.blocks) {
      final latest = stores[b.id] ??= {};
      for (final (id, op) in b.definitions) {
        switch (op) {
          case NewInstance() when locals.contains(id):
            for (final MapEntry(:key, :value)
                in (fields[id] ?? const <_Slot, (ValueId, MirOp)>{}).entries) {
              latest[key] = value.$1;
            }
          case WriteField(
                    receiver: final area,
                    field: final slot,
                    :final value,
                  ) ||
                  WriteCell(:final area, :final slot, :final value)
              when locals.contains(area):
            latest[(area, slot)] = value;
            erase.add(id);
          case ReadField(receiver: final area, field: final slot) ||
                  ReadCell(:final area, :final slot)
              when locals.contains(area):
            final field = (area, slot);
            aliases[id] = latest[field] ?? input(b.id, field);
          case ClassTag(:final receiver) when tags[receiver] != null:
            known[id] = tags[receiver]!;
          case IsNull(:final value) when tags.containsKey(value):
            known[id] = 0;
          default:
            break;
        }
      }
    }
    while (pending.isNotEmpty) {
      final _Input(block: b, :field) = pending.removeLast();
      if (b == body.blocks.first.id || maxValues != null && next > maxValues) {
        return body;
      }
      for (final p in predecessors[b]!) {
        if (!stores[p.id]!.containsKey(field)) input(p.id, field);
      }
    }
    merge();
    final promoted = _substitute(
      body.withBlocks(body.blocks.map(forward)),
      const {},
      next,
      aliases: aliases,
    );
    return promoted.withBlocks(pruneScalars(promoted.blocks));
  }

  /// Keeps a parameter only where paths merge different values. One less can
  /// leave another a single value, so this goes on until none goes.
  void merge() {
    ValueId use(ValueId value) {
      for (var v = aliases[value]; v != null; v = aliases[value]) {
        value = v;
      }
      return value;
    }

    for (var changed = true; changed;) {
      changed = false;
      for (final MapEntry(key: block, value: inputs) in incoming.entries) {
        for (final MapEntry(key: field, :value) in inputs.entries) {
          if (aliases.containsKey(value)) continue;
          final others = {
            for (final p in predecessors[block]!)
              use(stores[p.id]![field] ?? incoming[p.id]![field]!),
          }..remove(value);
          if (others.length != 1) continue;
          aliases[value] = others.single;
          changed = true;
        }
      }
    }
  }

  BasicBlock<MirOp> forward(BasicBlock<MirOp> b) {
    Edge pass(Edge edge) => Edge(edge.block, [
      ...edge.arguments,
      if (incoming[edge.block] case final slots?)
        for (final MapEntry(key: slot, :value) in slots.entries)
          if (!aliases.containsKey(value))
            stores[b.id]![slot] ?? incoming[b.id]![slot]!,
    ]);
    return b.changed(
      parameters: [
        ...b.parameters,
        if (incoming[b.id] case final slots?)
          for (final value in slots.values)
            if (!aliases.containsKey(value)) value,
      ],
      definitions: [
        for (final d in b.definitions)
          if (known[d.$1] case final n?)
            (d.$1, IntLiteral(n))
          else if (fields[d.$1] case final made?)
            ...made.values
          else if (!erase.contains(d.$1))
            d,
        ...?extra[b.id],
      ],
      end: b.end.mapEdges(pass),
    );
  }
}

/// Only the false arm of an explicit null test may discard incoming nulls.
ValueId? _nonNullReceiver(_LoopGraph graph, BlockId block) {
  if (graph.incoming[block] case [final parent]) {
    if (parent.end case Branch(:final condition, :final no)
        when no.block == block && no.arguments.isEmpty) {
      final test = graph.ops[condition];
      if (test is IsNull) return test.value;
    }
  }
  return null;
}

/// Follow all sources of a tag, visiting each definition once. A join
/// can describe a single class even around a loop.
int? _knownTag(
  _LoopGraph graph,
  ValueId value,
  int? Function(String)? constantTag,
  bool nonNull,
) {
  int? found;
  final seen = <ValueId>{};
  final pending = [value];
  while (pending.isNotEmpty) {
    final v = pending.removeLast();
    if (!seen.add(v)) continue;
    final op = graph.ops[v];
    if (op == null) {
      final sources = graph.arguments[v];
      if (sources == null) return null;
      pending.addAll(sources);
      continue;
    }
    if (nonNull && op is NullLiteral) continue;
    final tag = switch (op) {
      NewInstance(:final classTag) => classTag,
      NewByteList(:final classTag) => classTag,
      ConstantReference(:final symbol) => constantTag?.call(symbol),
      _ => null,
    };
    if (tag == null || found != null && tag != found) return null;
    found = tag;
  }
  return found;
}
