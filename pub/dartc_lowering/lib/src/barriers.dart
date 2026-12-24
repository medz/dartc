part of '../dartc_lowering.dart';

/// Where to tell the collector of an owner ahead of the stores into it, so
/// that a loop need not do it on every trip.
typedef _Ahead = ({
  MirFunction body,

  /// The owners to tell of at the end of a block.
  Map<BlockId, Set<ValueId>> last,

  /// Those that may be null or no object at all there.
  Set<(BlockId, ValueId)> unsure,

  /// The owners to tell of again when an allocation has collected.
  Map<ValueId, Set<ValueId>> renewed,
});

/// Null is no object, so nobody has to tell the collector who names it.
MirFunction _nameObjects(MirFunction body) {
  final ops = body.operations;
  bool isNull(ValueId value) => ops[value] is NullLiteral;
  return body.withBlocks([
    for (final b in body.blocks)
      b.changed(
        definitions: [
          for (final (id, op) in b.definitions)
            (
              id,
              switch (op) {
                WriteField(
                  :final receiver,
                  :final field,
                  :final value,
                  reference: true,
                  :final size,
                )
                    when isNull(value) =>
                  WriteField(receiver, field, value, size: size),
                WriteElement(:final array, :final index, :final value)
                    when op.reference && isNull(value) =>
                  WriteElement(array, index, value, reference: false),
                _ => op,
              },
            ),
        ],
      ),
  ]);
}

/// Nothing but a collection makes a store tell of its owner again. If the
/// usual paths of a loop collect only to make instances, it is enough to do so
/// before the loop, behind such a collection and on the way back from a rare
/// path that may collect. The owner can also be what a rare path replaces, like
/// the storage of a list that grows.
///
/// A loop has the owners that it stores into on a usual path. Each stands for
/// the parameters that take it over as well.
_Ahead _rememberAhead(MirFunction body, HeapCalls calls) {
  final ahead = _Barriers(body, calls);
  if (calls.collecting.isNotEmpty || body.blocks.any(ahead.allocates)) {
    for (final header in body.dominators.order) {
      if (body.dominators.loops[header] case final loop?) ahead.leave(loop);
    }
  }
  return (
    body: ahead.body(),
    last: ahead._last,
    unsure: ahead._unsure,
    renewed: ahead._renewed,
  );
}

final class _Barriers(final MirFunction _body, final HeapCalls _calls) {
  final _last = <BlockId, Set<ValueId>>{};
  final _renewed = <ValueId, Set<ValueId>>{};
  final _unsure = <(BlockId, ValueId)>{};
  final _between = <(BlockId, BlockId), Set<ValueId>>{};

  /// The owners that loops around already tell of, by block.
  final _served = <BlockId, Set<ValueId>>{};

  /// The block of each value and its place there, parameters before all.
  late final _places = <ValueId, (BlockId, int)>{
    for (final b in _body.blocks) ...{
      for (final p in b.parameters) p: (b.id, -1),
      for (final (i, (v, _)) in b.definitions.indexed) v: (b.id, i),
    },
  };

  /// Where an object is accessed.
  late final _accesses = () {
    final accesses = <ValueId, List<(BlockId, int)>>{};
    for (final b in _body.blocks) {
      for (final (i, (_, op)) in b.definitions.indexed) {
        final owner = switch (op) {
          FieldAccess(:final receiver) => receiver,
          ReadElement(:final array) ||
          WriteElement(:final array) ||
          ElementCount(:final array) => array,
          _ => null,
        };
        if (owner != null) (accesses[owner] ??= []).add((b.id, i));
      }
    }
    return accesses;
  }();

  BasicBlock<MirOp> _block(BlockId id) => _body.blockTable[id]!;

  bool allocates(BasicBlock<MirOp> block) =>
      block.definitions.any((d) => _calls.mayCollect(d.$2));

  /// The owner that [op] stores a reference into.
  static ValueId? _owner(MirOp op) => switch (op) {
    WriteField(:final receiver, reference: true) => receiver,
    WriteElement(:final array, reference: true) => array,
    _ => null,
  };

  void leave(Set<BlockId> loop) {
    final usual = _usual(loop);
    if (usual == null) return;
    for (final id in usual) {
      if (_block(id).cold) continue;
      for (final (_, op) in _block(id).definitions) {
        final owner = _owner(op);
        if (owner == null || _served[id]?.contains(owner) == true) continue;
        if (_sameAs(owner, loop, usual) case final same?) {
          _take(same, usual);
        }
      }
    }
  }

  /// The blocks of [loop] without the rare ones that may lie behind a
  /// collection there, or null if a usual one collects for more than an
  /// instance.
  Set<BlockId>? _usual(Set<BlockId> loop) {
    bool makes(MirOp op) => op is NewInstance;
    final rare = <BlockId>{};
    final pending = <BlockId>[];
    for (final id in loop) {
      final block = _block(id);
      if (block.cold) {
        if (allocates(block)) pending.add(id);
      } else if (block.definitions.any(
        (d) => _calls.mayCollect(d.$2) && !makes(d.$2),
      )) {
        return null;
      }
    }
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (!loop.contains(id) || !_block(id).cold || !rare.add(id)) continue;
      pending.addAll(_block(id).end.edges.map((edge) => edge.block));
    }
    return loop.difference(rare);
  }

  /// The parameters that [owner] comes through on usual paths, with where it
  /// comes from outside of [loop], or null if a usual path makes or reads it.
  Set<ValueId>? _sameAs(ValueId owner, Set<BlockId> loop, Set<BlockId> usual) {
    final same = <ValueId>{}, pending = [owner];
    while (pending.isNotEmpty) {
      final v = pending.removeLast();
      final (home, _) = _places[v]!;
      if (!same.add(v) || !loop.contains(home)) continue;
      final at = _block(home).parameters.indexOf(v);
      if (at < 0 || !usual.contains(home)) return null;
      for (final before in _body.incoming[home]!) {
        if (!usual.contains(before.id)) continue;
        for (final edge in before.end.edges) {
          if (edge.block == home) pending.add(edge.arguments[at]);
        }
      }
    }
    return same;
  }

  void _take(Set<ValueId> same, Set<BlockId> usual) {
    final needed = _neededIn(same, usual);
    final renewed = {for (final id in usual) ..._renewedIn(id, needed, same)};
    bool isSure(MapEntry<ValueId, Set<ValueId>> e) {
      final (home, at) = _places[e.key]!;
      return e.value.every((v) => _isObject(v, home, at));
    }

    if (!renewed.entries.every(isSure)) {
      return;
    }
    renewed.forEach((v, owners) => (_renewed[v] ??= {}).addAll(owners));
    for (final id in usual) {
      (_served[id] ??= {}).addAll(same);
      final wanted = needed[id];
      if (wanted == null) continue;
      for (final before in _body.incoming[id] ?? const <Never>[]) {
        if (usual.contains(before.id)) continue;
        for (final edge in before.end.edges) {
          if (edge.block == id) _on(before, edge, wanted);
        }
      }
    }
  }

  /// Which of [same] a store may still read at the start of each block.
  Map<BlockId, Set<ValueId>> _neededIn(Set<ValueId> same, Set<BlockId> usual) {
    final needed = <BlockId, Set<ValueId>>{};
    final pending = <(BlockId, ValueId)>[
      for (final id in usual)
        for (final (_, op) in _block(id).definitions)
          if (_owner(op) case final owner? when same.contains(owner))
            (id, owner),
    ];
    while (pending.isNotEmpty) {
      final (id, v) = pending.removeLast();
      if (!(needed[id] ??= {}).add(v)) continue;
      final at = _block(id).parameters.indexOf(v);
      for (final before in _body.incoming[id] ?? const <Never>[]) {
        if (!usual.contains(before.id)) continue;
        for (final edge in before.end.edges) {
          if (edge.block != id) continue;
          pending.add((before.id, at < 0 ? v : edge.arguments[at]));
        }
      }
    }
    return needed;
  }

  Set<ValueId> _neededAfter(BlockId id, Map<BlockId, Set<ValueId>> needed) => {
    for (final Edge(:block, :arguments) in _block(id).end.edges)
      for (final v in needed[block] ?? const <ValueId>{})
        switch (_block(block).parameters.indexOf(v)) {
          < 0 => v,
          final at => arguments[at],
        },
  };

  /// What a store may still read behind each allocation in the block at [id].
  Map<ValueId, Set<ValueId>> _renewedIn(
    BlockId id,
    Map<BlockId, Set<ValueId>> needed,
    Set<ValueId> same,
  ) {
    final after = _neededAfter(id, needed);
    final renewed = <ValueId, Set<ValueId>>{};
    for (final (v, op) in _block(id).definitions.reversed) {
      if (_owner(op) case final owner? when same.contains(owner)) {
        after.add(owner);
      } else if (_calls.mayCollect(op) && after.isNotEmpty) {
        renewed[v] = {...after};
      }
    }
    return renewed;
  }

  /// Whether [v] is an object at the place [at] in [block], because it was made
  /// as one or accessed on every way there. A later access can lie behind a
  /// test of what [v] is.
  bool _isObject(ValueId v, BlockId block, int at) =>
      _isMade(v) ||
      (_accesses[v] ?? const []).any(
        (a) =>
            a.$1 == block ? a.$2 < at : _body.dominators.dominates(a.$1, block),
      );

  bool _isMade(ValueId value) {
    final seen = <ValueId>{}, pending = [value];
    while (pending.isNotEmpty) {
      final v = pending.removeLast();
      if (!seen.add(v)) continue;
      final (home, _) = _places[v]!;
      final at = _block(home).parameters.indexOf(v);
      if (at < 0) {
        final op = _body.operations[v];
        if (op is! ConstantReference && op!.effects.allocates.isEmpty) {
          return false;
        }
      } else {
        final sources = _body.incoming[home];
        if (sources == null) return false;
        for (final edge in sources.expand((b) => b.end.edges)) {
          if (edge.block == home) pending.add(edge.arguments[at]);
        }
      }
    }
    return true;
  }

  void _on(BasicBlock<MirOp> before, Edge edge, Set<ValueId> wanted) {
    final parameters = _block(edge.block).parameters;
    final owners = {
      for (final v in wanted)
        switch (parameters.indexOf(v)) {
          < 0 => v,
          final at => edge.arguments[at],
        },
    }..removeWhere((v) => _body.operations[v] is ConstantReference);
    if (owners.isEmpty) return;
    for (final v in owners) {
      if (!_isObject(v, before.id, before.definitions.length)) {
        _unsure.add((before.id, v));
      }
    }
    if (before.end is Jump) {
      (_last[before.id] ??= {}).addAll(owners);
    } else {
      (_between[(before.id, edge.block)] ??= {}).addAll(owners);
    }
  }

  /// The function with a block for each way on which something is told.
  MirFunction body() {
    if (_between.isEmpty) return _body;
    var next = _body.blockLimit;
    final blocks = <BasicBlock<MirOp>>[];
    for (final b in _body.blocks) {
      final ways = <BasicBlock<MirOp>>[];
      final end = b.end.mapEdges((edge) {
        final owners = _between[(b.id, edge.block)];
        if (owners == null) return edge;
        final id = BlockId(next++);
        _last[id] = owners;
        _unsure.addAll([
          for (final v in owners)
            if (_unsure.contains((b.id, v))) (id, v),
        ]);
        ways.add(BasicBlock(id, const [], const [], Jump(edge), cold: b.cold));
        return Edge(id);
      });
      blocks
        ..add(b.changed(end: end))
        ..addAll(ways);
    }
    return _body.withBlocks(blocks);
  }
}
