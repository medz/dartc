part of '../dartc_optimize.dart';

/// Leaves a field that a loop writes on its usual paths in a register, and
/// writes it back where something may read it: before the calls in cold blocks
/// and behind the loop. That may take two writes for each one that goes away,
/// for then what the field would hold needs no second parameter in the loop.
/// A usual path with a call would need a register that the function saves, so
/// such a loop writes as before.
MirFunction _writeBack(MirFunction body) {
  if (body.dominators.loops.isEmpty) return body;
  final back = _WriteBacks(body);
  return back.found ? _numberValues(back.result()) : body;
}

final class const _Field(
  final ValueId owner,
  final int number,
  final int size,
) {
  @override
  bool operator ==(Object other) =>
      other is _Field &&
      owner == other.owner &&
      number == other.number &&
      size == other.size;

  @override
  int get hashCode => Object.hash(owner, number, size);
}

final class _WriteBacks(final MirFunction _body) {
  late final _graph = _LoopGraph(_body);
  late final _loops = _Loops(_graph, _body.dominators);
  late var _next = _body.valueLimit;
  late var _nextBlock = _body.blockLimit;

  /// The loops that keep each field, the writes in them that go away, and those
  /// that write a field back.
  final _kept = <_Field, List<Set<BlockId>>>{};
  final _gone = <ValueId, _Field>{}, _back = <ValueId, _Field>{};

  /// The fields to write back before a call and on the way between two blocks.
  final _before = <ValueId, List<_Field>>{};
  final _behind = <(BlockId, BlockId), Set<_Field>>{};
  bool get found => _gone.isNotEmpty;

  this {
    for (final header in _loops.dominators.order) {
      final loop = _loops.blocks(header);
      if (loop.isEmpty || _graph.blocks[header]!.cold) continue;
      _written(loop).forEach((field, writes) => _keep(loop, field, writes));
    }
  }

  /// The words that the usual paths of [loop] write to objects that were there
  /// before it.
  Map<_Field, List<ValueId>> _written(Set<BlockId> loop) {
    final found = <_Field, List<ValueId>>{};
    for (final id in loop) {
      final block = _graph.blocks[id]!;
      if (block.cold) continue;
      for (final (v, op) in block.definitions) {
        if (op
            case WriteField(
              :final receiver,
              :final field,
              :final size,
              reference: false,
              memo: false,
            )
            when !loop.contains(_loops.homes.block(receiver))) {
          final place = _Field(receiver, field, size), kept = _kept[place];
          if (kept != null && kept.any((l) => l.contains(id))) continue;
          (found[place] ??= []).add(v);
        }
      }
    }
    return found;
  }

  void _keep(Set<BlockId> loop, _Field field, List<ValueId> writes) {
    if (loop
        .map((id) => _graph.blocks[id]!)
        .where((b) => !b.cold)
        .expand((b) => b.definitions)
        .any((d) => d.$2.effects.calls || _mayRead(d.$2, field))) {
      return;
    }
    final changed = _changedAt(loop, field, writes);
    final calls = <ValueId>[], ways = <(BlockId, BlockId)>[];
    for (final id in loop) {
      final block = _graph.blocks[id]!;
      var now = changed.contains(id);
      for (final (v, op) in block.definitions) {
        if (now && !writes.contains(v) && _mayRead(op, field)) {
          calls.add(v);
          now = false;
        }
        now = _changes(now, v, op, field, writes);
      }
      if (!now) continue;
      for (final edge in block.end.edges) {
        if (!loop.contains(edge.block)) ways.add((id, edge.block));
      }
    }
    if (calls.length + ways.length > 2 * writes.length) return;
    (_kept[field] ??= []).add(loop);
    for (final v in writes) {
      _gone[v] = field;
    }
    for (final v in calls) {
      (_before[v] ??= []).add(field);
    }
    for (final way in ways) {
      (_behind[way] ??= {}).add(field);
    }
  }

  /// Whether [op] may look at [field], or change it in another way than a
  /// write to its own object does.
  bool _mayRead(MirOp op, _Field field) {
    bool touches(ValueId owner) =>
        owner == field.owner || !_loops.differ(owner, field.owner);
    bool among(Set<(int, int)> places, List<ValueId> arguments) => places.any(
      (p) => p.$2 == field.number && (p.$1 < 0 || touches(arguments[p.$1])),
    );
    return switch (op) {
      ReadField(:final receiver, field: final other) =>
        other == field.number && touches(receiver),
      WriteField(:final receiver, field: final other) =>
        other == field.number && receiver != field.owner && touches(receiver),
      StaticCall(
        :final arguments,
        writes: CallWrites(:final fields, :final reads?),
      ) =>
        among(fields, arguments) || among(reads, arguments),
      _ => op.effects.calls || op.effects.reads.contains(MemoryKind.fields),
    };
  }

  /// Whether the object lacks the word after [op], if it lacked it [before].
  bool _changes(
    bool before,
    ValueId v,
    MirOp op,
    _Field field,
    List<ValueId> writes,
  ) => switch (op) {
    WriteField(:final receiver, field: final other)
        when receiver == field.owner && other == field.number =>
      writes.contains(v),
    _ => before,
  };

  /// The blocks of [loop] that some path enters with a word that the object
  /// lacks. The set only grows.
  Set<BlockId> _changedAt(
    Set<BlockId> loop,
    _Field field,
    List<ValueId> writes,
  ) {
    final changed = <BlockId>{}, pending = [...loop];
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      var now = changed.contains(id);
      for (final (v, op) in _graph.blocks[id]!.definitions) {
        now &= writes.contains(v) || !_mayRead(op, field);
        now = _changes(now, v, op, field, writes);
      }
      if (!now) continue;
      for (final edge in _graph.blocks[id]!.end.edges) {
        if (loop.contains(edge.block) && changed.add(edge.block)) {
          pending.add(edge.block);
        }
      }
    }
    return changed;
  }

  /// Reads [field] and writes the same back, which changes nothing yet.
  List<(ValueId, MirOp)> _copy(_Field field) {
    final _Field(:owner, :number, :size) = field;
    final read = ValueId(_next++), write = ValueId(_next++);
    _back[write] = field;
    return [
      (read, ReadField(owner, number, size: size)),
      (write, WriteField(owner, number, read, size: size)),
    ];
  }

  /// The function without those writes, for the fields that no read is left of.
  /// One would find what the loop no longer writes.
  MirFunction result() {
    final body = _shareReads(_body.withBlocks(_body.blocks.expand(_copied)));
    final read = {
      for (final b in body.blocks)
        for (final (v, op) in b.definitions)
          if (op is ReadField && v.index >= _body.valueLimit) op.field,
    };
    bool stays(ValueId v) => switch ((_gone[v], _back[v])) {
      (final field?, _) => read.contains(field.number),
      (_, final field?) => !read.contains(field.number),
      _ => true,
    };
    return body.withBlocks([
      for (final b in body.blocks)
        b.changed(definitions: b.definitions.where((d) => stays(d.$1))),
    ]);
  }

  Iterable<BasicBlock<MirOp>> _copied(BasicBlock<MirOp> block) {
    final ways = <BasicBlock<MirOp>>[];
    final end = block.end.mapEdges((edge) {
      final fields = _behind[(block.id, edge.block)];
      if (fields == null) return edge;
      final id = BlockId(_nextBlock++);
      final cold = block.cold || _graph.blocks[edge.block]!.cold;
      ways.add(
        BasicBlock(id, const [], fields.expand(_copy), Jump(edge), cold: cold),
      );
      return Edge(id);
    });
    return [
      block.changed(
        definitions: [
          for (final d in block.definitions) ...[
            ...?_before[d.$1]?.expand(_copy),
            d,
          ],
        ],
        end: end,
      ),
      ...ways,
    ];
  }
}
