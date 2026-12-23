part of '../dartc_optimize.dart';

/// Leads each edge that decides the branch of the block it enters straight to
/// the arm that the branch takes. The arms get what they and the blocks behind
/// them read of that block as parameters. The header of a loop stays the only
/// way in.
MirFunction _passDecided(MirFunction body) {
  for (;;) {
    final next = _Decided(body).lead();
    if (identical(next, body)) return body;
    body = next;
  }
}

final class _Decided(final MirFunction _body) {
  late final _graph = _LoopGraph(_body);
  late final _dominators = _body.dominators;
  late final _readers = _findReaders();
  late var _next = _body.valueLimit;

  /// Blocks of this round. What one test changes no other may.
  final _touched = <BlockId>{};
  final _edges = <Edge, Edge>{};
  final _added = <BlockId, Map<ValueId, ValueId>>{};

  /// What a test and the block behind both its arms define from now on.
  final _defined = <BlockId, List<(ValueId, MirOp)>>{};

  Map<ValueId, Set<BlockId>> _findReaders() {
    final readers = <ValueId, Set<BlockId>>{};
    for (final b in _body.blocks) {
      for (final v in [
        for (final (_, op) in b.definitions) ...op.inputs,
        ...b.end.inputs,
      ]) {
        (readers[v] ??= {}).add(b.id);
      }
    }
    return readers;
  }

  MirFunction lead() {
    for (final test in _body.blocks.skip(1)) {
      if (test.end case Branch(:final condition, :final yes, :final no)
          when test.parameters.isNotEmpty) {
        _lead(test, condition, yes, no);
      }
    }
    return _edges.isEmpty ? _body : _rewritten();
  }

  void _lead(BasicBlock<MirOp> test, ValueId condition, Edge yes, Edge no) {
    final before = {...?_graph.incoming[test.id]};
    if (before.any((b) => b.id.index >= test.id.index)) return;
    final decided = <Edge, Edge>{
      for (final b in before)
        // Nothing but a caught call may enter its handler.
        if (b.end is! Catch)
          for (final edge in b.end.edges)
            if (edge.block == test.id)
              if (_holds(test, condition, edge) case final holds?)
                edge: holds ? yes : no,
    };
    if (decided.isEmpty) return;
    final arms = {yes.block, no.block};
    final (:kept, :sunk, :join) = _sink(test, arms);
    if (kept.any((d) => d.$2 is! ScalarOp)) return;
    final changed = {
      test.id,
      ...arms,
      ?join,
      for (final b in before)
        if (b.end.edges.any(decided.containsKey)) b.id,
    };
    if (changed.any(_touched.contains)) return;
    final own = {for (final (v, _) in kept) v};
    final needed = _needed(test, arms, own);
    if (needed == null ||
        [yes, no].any((e) => e.arguments.any(own.contains)) ||
        sunk.any(
          (d) => d.$2.inputs.any(
            (v) => own.contains(v) || test.parameters.contains(v),
          ),
        )) {
      return;
    }
    _touched.addAll(changed);
    if (sunk.isNotEmpty) {
      _defined[test.id] = kept;
      _defined[join!] = [...sunk, ..._graph.blocks[join]!.definitions];
    }
    for (final MapEntry(key: arm, value: values) in needed.entries) {
      _added[arm] = {for (final v in values) v: ValueId(_next++)};
    }
    Edge full(Edge arm) =>
        Edge(arm.block, [...arm.arguments, ...needed[arm.block]!]);
    _edges[yes] = full(yes);
    _edges[no] = full(no);
    for (final MapEntry(key: way, value: arm) in decided.entries) {
      final given = Map.fromIterables(test.parameters, way.arguments);
      _edges[way] = Edge(arm.block, [
        for (final v in full(arm).arguments) given[v] ?? v,
      ]);
    }
  }

  /// The parameters of [test] that each of its [arms] has to get, or null if
  /// something else reads one, or what is its [own].
  Map<BlockId, List<ValueId>>? _needed(
    BasicBlock<MirOp> test,
    Set<BlockId> arms,
    Set<ValueId> own,
  ) {
    final needed = {for (final arm in arms) arm: <ValueId>[]};
    for (final v in [...test.parameters, ...own]) {
      for (final reader in _readers[v] ?? const <BlockId>{}) {
        if (reader == test.id) continue;
        final arm = arms
            .where((arm) => _dominators.dominates(arm, reader))
            .firstOrNull;
        if (arm == null || own.contains(v)) return null;
        if (!needed[arm]!.contains(v)) needed[arm]!.add(v);
      }
    }
    // Another way into an arm has nothing to give it.
    final alone = arms.every(
      (arm) =>
          needed[arm]!.isEmpty ||
          _graph.incoming[arm]!.every((b) => b.id == test.id),
    );
    return alone ? needed : null;
  }

  /// Splits the definitions of [test] into those that it needs to test and
  /// those that the block behind both [arms] can make as well.
  ({List<(ValueId, MirOp)> kept, List<(ValueId, MirOp)> sunk, BlockId? join})
  _sink(BasicBlock<MirOp> test, Set<BlockId> arms) {
    final inner = [
      for (final arm in arms)
        if (_isPlain(test, arm)) _graph.blocks[arm]!,
    ];
    final join = {
      for (final arm in arms) arm,
      for (final b in inner) (b.end as Jump).edge.block,
    }.difference({for (final b in inner) b.id}).singleOrNull;
    final from = {test.id, for (final b in inner) b.id};
    if (join == null ||
        _graph.incoming[join]!.any((b) => !from.contains(b.id))) {
      return (kept: test.definitions, sunk: const [], join: null);
    }
    final read = {
      ...test.end.inputs,
      for (final b in inner) ...[
        for (final (_, op) in b.definitions) ...op.inputs,
        ...b.end.inputs,
      ],
    };
    final kept = <(ValueId, MirOp)>[], sunk = <(ValueId, MirOp)>[];
    for (final d in test.definitions.reversed) {
      if (read.contains(d.$1)) {
        kept.add(d);
        read.addAll(d.$2.inputs);
      } else {
        sunk.add(d);
      }
    }
    return (
      kept: kept.reversed.toList(),
      sunk: sunk.reversed.toList(),
      join: join,
    );
  }

  /// Whether [arm] only computes words between [test] and a jump.
  bool _isPlain(BasicBlock<MirOp> test, BlockId arm) {
    final block = _graph.blocks[arm]!;
    return block.end is Jump &&
        block.definitions.every((d) => d.$2 is ScalarOp) &&
        _graph.incoming[arm]!.every((b) => b.id == test.id);
  }

  /// Whether the condition of [test] holds on the way through [edge], if
  /// literals tell.
  bool? _holds(BasicBlock<MirOp> test, ValueId condition, Edge edge) {
    final word = _known(_graph, test, condition, {
      for (final (i, p) in test.parameters.indexed)
        p: _literalOf(_graph, edge.arguments[i]),
    });
    return word == null ? null : word != 0;
  }

  MirFunction _rewritten() {
    final arms = _added.keys.toList();
    return _body.withBlocks(
      _reachable([
        for (final b in _body.blocks)
          () {
            final names = {
              for (final arm in arms)
                if (_added[arm]!.isNotEmpty &&
                    _dominators.reaches(b.id) &&
                    _dominators.dominates(arm, b.id))
                  ..._added[arm]!,
            };
            ValueId use(ValueId v) => names[v] ?? v;
            final led = b.changed(
              parameters: [...b.parameters, ...?_added[b.id]?.values],
              definitions: _defined[b.id],
              end: b.end.mapEdges((e) => _edges[e] ?? e),
            );
            return names.isEmpty ? led : led.reading(use);
          }(),
      ]),
    );
  }
}

int? _literalOf(_LoopGraph graph, ValueId v) => switch (graph.ops[v]) {
  IntLiteral(:final value) => value,
  NullLiteral() => 0,
  _ => null,
};

/// The word [v] behind the definitions of [test], if [known] and literals
/// tell. [known] learns what they define.
int? _known(
  _LoopGraph graph,
  BasicBlock<MirOp> test,
  ValueId v,
  Map<ValueId, int?> known,
) {
  int? read(ValueId v) =>
      known.containsKey(v) ? known[v] : _literalOf(graph, v);
  for (final (id, op) in test.definitions) {
    known[id] = switch (op) {
      IntLiteral() || NullLiteral() => _literalOf(graph, id),
      IsNull(:final value) => switch (read(value)) {
        final n? => n == 0 ? 1 : 0,
        null => null,
      },
      BinaryWord(:final left, :final right) => switch ((
        read(left),
        read(right),
      )) {
        (final a?, final b?) => _Numbers._computed(op, a, b),
        _ => null,
      },
      _ => null,
    };
  }
  return read(v);
}
