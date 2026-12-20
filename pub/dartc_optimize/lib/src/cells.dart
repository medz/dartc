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
  final parents = graph.incoming;
  final tags = <(ValueId, bool), int?>{};
  int? tag(ValueId value, {bool nonNull = false}) => tags.putIfAbsent((
    value,
    nonNull,
  ), () => _knownTag(graph, value, constantTag, nonNull));
  final values = <ValueId, int>{};
  final aliases = <ValueId, ValueId>{};
  final blocks = <BasicBlock<MirOp>>[];
  for (final b in body.blocks) {
    final defs = <(ValueId, MirOp)>[];
    final checked = _nonNullReceiver(graph, b.id);
    for (final (id, op) in b.definitions) {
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
  final joined = body.withBlocks(_joinAdjacent(live, parents, aliases));
  aliases.addAll(_freshReads(joined));
  return aliases.isEmpty
      ? joined
      : _substitute(joined, const {}, joined.valueLimit, aliases: aliases);
}

List<BasicBlock<MirOp>> _joinAdjacent(
  List<BasicBlock<MirOp>> live,
  Map<BlockId, List<BasicBlock<MirOp>>> parents,
  Map<ValueId, ValueId> aliases,
) {
  final result = <BasicBlock<MirOp>>[];
  for (var i = 0; i < live.length;) {
    final first = live[i++];
    var end = first.end;
    List<(ValueId, MirOp)>? defs;
    while (i < live.length &&
        end is Jump &&
        end.edge.block == live[i].id &&
        parents[live[i].id]?.length == 1) {
      final block = live[i++];
      for (final (i, parameter) in block.parameters.indexed) {
        aliases[parameter] = end.edge.arguments[i];
      }
      (defs ??= [...first.definitions]).addAll(block.definitions);
      end = block.end;
    }
    result.add(
      defs == null
          ? first
          : BasicBlock(first.id, first.parameters, defs, end, cold: first.cold),
    );
  }
  return result;
}

/// Forward only private storage. Scalar cells can cross a join if every
/// reaching write supplies the same word. Keep reference fields local.
MirFunction _promoteCells(
  MirFunction body,
  Map<ValueId, BlockId> cells, {
  bool references = false,
}) {
  final graph = _LoopGraph(body);
  final flow = _CellWrites(graph);
  final reads = <(ValueId, BlockId, _Slot, ValueId?)>[];
  for (final block in body.blocks) {
    for (final (id, op) in block.definitions) {
      switch (op) {
        case ReadCell(:final area, :final slot) ||
            ReadField(receiver: final area, field: final slot):
          final owner = cells[area];
          if (owner == null) continue;
          final field = (area, slot);
          final value = flow.writes[(block.id, field)];
          if (owner == block.id ? value == null : op is ReadField) {
            cells.remove(area);
          } else {
            reads.add((id, block.id, field, value));
          }
        case WriteCell(:final area, :final slot, :final value) ||
            WriteField(receiver: final area, field: final slot, :final value):
          cells.remove(value);
          if (op is WriteField && cells[area] != block.id) {
            cells.remove(area);
          } else if (cells.containsKey(area)) {
            flow.writes[(block.id, (area, slot))] = value;
          }
        case KeepAlive(:final value):
          if (references) cells.remove(value);
        default:
          mirInputs(op).forEach(cells.remove);
      }
    }
    block.end.inputs.forEach(cells.remove);
  }
  if (cells.isEmpty) return body;

  final aliases = <ValueId, ValueId>{};
  for (final (id, block, field, local) in reads) {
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
  for (final (id, _, field, _) in reads) {
    if (!cells.containsKey(field.$1)) aliases.remove(id);
  }
  return _forwardCells(graph, cells, aliases);
}

final class _CellWrites(final _LoopGraph graph) {
  final writes = <(BlockId, _Slot), ValueId>{};
  late final entries = <(BlockId, _Slot), ValueId>{};

  // Walk backward to the nearest store on each path. A back edge can
  // reach a store after the read, but never cross the allocation. Each
  // visited entry is cached on success. A conflict retires the whole area.
  ValueId? source(BlockId at, _Slot field, BlockId owner) {
    if (entries[(at, field)] case final word?) return word;
    ValueId? found;
    final pending = [at], seen = {at};
    while (pending.isNotEmpty) {
      final parents = graph.incoming[pending.removeLast()];
      if (parents == null) return null;
      for (final parent in parents) {
        final key = (parent.id, field);
        final word = writes[key] ?? entries[key];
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
      entries[(block, field)] = found;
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
    return mapTransfer(transfer, use, (id) => id);
  }

  return graph.body.withBlocks(
    _reachable([
      for (final b in graph.body.blocks)
        BasicBlock(
          b.id,
          b.parameters,
          [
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
          ],
          end(b),
          cold: b.cold,
        ),
    ]),
  );
}

/// A captured variable whose environment address never escapes can stay
/// in SSA. Each read needs the last local store or the incoming value. Each
/// (block, slot) enters the backwards worklist at most once, including loops.
MirFunction promoteCaptures(
  MirFunction body,
  Set<int> environments, {
  required int maxValues,
}) {
  if (environments.isEmpty) return body;
  final entry = body.blocks.first;
  final locals = {
    for (final (id, op) in entry.definitions)
      if (op is NewInstance &&
          op.storage == .heap &&
          environments.contains(op.classTag))
        id,
  };
  if (locals.isEmpty) return body;
  // Passing the address, keeping it alive or even storing it in another
  // field disqualifies the whole environment.
  for (final b in body.blocks) {
    for (final (_, op) in b.definitions) {
      switch (op) {
        case ReadField():
          break;
        case WriteField(:final value):
          locals.remove(value);
        default:
          mirInputs(op).forEach(locals.remove);
      }
    }
    b.end.inputs.forEach(locals.remove);
  }
  if (locals.isEmpty) return body;

  return _CaptureFlow(body, locals).promote(maxValues);
}

typedef _Slot = (ValueId, int);

/// Only the owner runs the sole listener, after [root] has returned. The
/// sender can append more messages but cannot enter this batch. If neither
/// activation exposes the scalar area, only the next batch needs its stores.
/// [batch] wraps the original listener in [bodies] with a separate entry
/// and a single return after the loop.
MirFunction promoteListenerCaptures(
  MirFunction batch,
  Declaration root,
  Map<Declaration, MirFunction> bodies, {
  required int maxValues,
}) {
  ValueId? area;
  final slots = <int>{}, written = <int>{};
  for (final f in bodies.values) {
    if (!f.callees.contains(callbackStorage)) continue;
    final listener = f.declaration == batch.declaration;
    if (!listener && f.declaration != root) return batch;
    final address = [
      for (final b in f.blocks)
        for (final (id, op) in b.definitions)
          if (op is StaticCall && op.target == callbackStorage) id,
    ].singleOrNull;
    if (address == null) return batch;
    if (listener) area = address;
    for (final b in f.blocks) {
      for (final (_, op) in b.definitions) {
        switch (op) {
          case ReadCell(:final slot, :final area) when area == address:
            if (listener) slots.add(slot);
          case WriteCell(:final slot, :final area, :final value)
              when area == address && value != address:
            if (listener) {
              slots.add(slot);
              written.add(slot);
            }
          default:
            if (mirInputs(op).contains(address)) return batch;
        }
      }
      if (b.end.inputs.contains(address)) return batch;
    }
  }
  final exit = batch.blocks.where((b) => b.end is Return).singleOrNull;
  if (area == null || exit == null || written.isEmpty) return batch;
  final flow = _CaptureFlow(batch, {area});
  final entry = batch.blocks.first.id;
  final initial = flow.stores[entry] = {};
  final load = flow.extra[entry] = [(area, StaticCall(callbackStorage, []))];
  final save = flow.extra[exit.id] = [];
  for (final slot in slots) {
    final key = (area, slot);
    final value = initial[key] = ValueId(flow.next++);
    load.add((value, ReadCell(area, slot)));
    if (written.contains(slot)) {
      final last = flow.input(exit.id, key);
      save.add((ValueId(flow.next++), WriteCell(area, slot, last)));
    }
  }
  return flow.promote(maxValues);
}

final class _CaptureFlow(final MirFunction body, final Set<ValueId> locals) {
  final stores = <BlockId, Map<_Slot, ValueId>>{};
  final extra = <BlockId, List<(ValueId, MirOp)>>{};
  final incoming = <BlockId, Map<_Slot, ValueId>>{};
  final pending = <(BlockId, _Slot)>[];
  final aliases = <ValueId, ValueId>{};
  late final erase = <ValueId>{...locals};
  late var next = body.valueLimit;

  late final predecessors = _LoopGraph(body).incoming;

  ValueId input(BlockId b, _Slot field) =>
      (incoming[b] ??= {}).putIfAbsent(field, () {
        pending.add((b, field));
        return ValueId(next++);
      });

  MirFunction promote(int maxValues) {
    for (final b in body.blocks) {
      final latest = stores[b.id] ??= {};
      for (final (id, op) in b.definitions) {
        switch (op) {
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
          default:
            break;
        }
      }
    }
    while (pending.isNotEmpty) {
      final (b, field) = pending.removeLast();
      if (b == body.blocks.first.id || next > maxValues) return body;
      for (final p in predecessors[b]!) {
        if (!stores[p.id]!.containsKey(field)) input(p.id, field);
      }
    }
    merge();
    return _substitute(
      body.withBlocks(body.blocks.map(forward)),
      const {},
      next,
      aliases: aliases,
    );
  }

  void merge() {
    // A branch with no store forwards the same name along both arms.
    // Keep a parameter only where paths merge different values.
    for (final b in body.blocks) {
      final inputs = incoming[b.id];
      if (inputs == null) continue;
      final parents = predecessors[b.id]!;
      if (parents.length > 1 && parents.any((p) => p.id.index >= b.id.index)) {
        continue;
      }
      for (final MapEntry(key: field, :value) in inputs.entries) {
        final names = <ValueId>{};
        for (final p in parents) {
          final name = stores[p.id]![field] ?? incoming[p.id]![field]!;
          names.add(aliases[name] ?? name);
        }
        if (names.length == 1) aliases[value] = names.single;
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
    return BasicBlock(
      b.id,
      [
        ...b.parameters,
        if (incoming[b.id] case final slots?)
          for (final value in slots.values)
            if (!aliases.containsKey(value)) value,
      ],
      [
        for (final d in b.definitions)
          if (!erase.contains(d.$1)) d,
        ...?extra[b.id],
      ],
      switch (b.end) {
        Jump(:final edge) => Jump(pass(edge)),
        Branch(:final condition, :final yes, :final no) => Branch(
          condition,
          pass(yes),
          pass(no),
        ),
        final end => end,
      },
      cold: b.cold,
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

/// A fresh allocation's own stores supply its first reads. At a join
/// keep only identical stores reaching it from every predecessor. A
/// missing predecessor (including a back edge) supplies no facts.
Map<ValueId, ValueId> _freshReads(MirFunction body) {
  final result = <ValueId, ValueId>{};
  final out = <BlockId, (ValueId, Map<int, ValueId>)>{};
  late final parents = _LoopGraph(body).incoming;
  (ValueId, Map<int, ValueId>)? incoming(BlockId block) {
    final edges = parents[block];
    if (edges == null) return null;
    final first = out[edges.first.id];
    if (first == null) return null;
    final (receiver, stored) = first;
    final fields = {...stored};
    for (final b in edges.skip(1)) {
      final other = out[b.id];
      if (other == null || other.$1 != receiver) return null;
      fields.removeWhere((k, v) => other.$2[k] != v);
    }
    return (receiver, fields);
  }

  for (final b in body.blocks) {
    var fresh = out.isEmpty ? null : incoming(b.id);
    for (final (id, op) in b.definitions) {
      if (op is NewInstance) {
        fresh = (id, <int, ValueId>{});
      } else if (fresh != null) {
        final (receiver, fields) = fresh;
        if (op is WriteField && op.receiver == receiver) {
          fields[op.field] = op.value;
        } else if (op is ReadField) {
          final old = fields[op.field];
          if (receiver == op.receiver && old != null) result[id] = old;
        } else if (!_arithmetic(op) && op is! ValueTag && op is! ClassTag) {
          fresh = null;
        }
      }
    }
    if (fresh != null && fresh.$2.isNotEmpty) out[b.id] = fresh;
  }
  return result;
}
