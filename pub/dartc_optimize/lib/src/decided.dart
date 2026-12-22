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
  late final _dominators = Dominators(_body.blocks);
  late final _readers = _findReaders();
  late var _next = _body.valueLimit;

  /// Blocks of this round. What one test changes no other may.
  final _touched = <BlockId>{};
  final _edges = <BlockId, Map<BlockId, Edge>>{};
  final _added = <BlockId, Map<ValueId, ValueId>>{};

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
          when yes.block != no.block &&
              test.parameters.isNotEmpty &&
              test.definitions.every((d) => d.$2 is ScalarOp)) {
        _lead(test, condition, yes, no);
      }
    }
    return _edges.isEmpty ? _body : _rewritten();
  }

  void _lead(BasicBlock<MirOp> test, ValueId condition, Edge yes, Edge no) {
    final before = _graph.incoming[test.id] ?? const [];
    if (before.any((b) => b.id.index >= test.id.index)) return;
    final decided = <BlockId, Edge>{
      for (final b in before)
        // Nothing but a caught call may enter its handler.
        if (b.end is! Catch)
          if (b.end.edges.where((e) => e.block == test.id).toList() case [
            final edge,
          ])
            if (_holds(test, condition, edge) case final holds?)
              b.id: holds ? yes : no,
    };
    if (decided.isEmpty) return;
    final arms = [yes.block, no.block];
    final changed = {test.id, ...arms, ...decided.keys};
    if (changed.any(_touched.contains)) return;
    final own = {for (final (v, _) in test.definitions) v};
    final needed = {for (final arm in arms) arm: <ValueId>[]};
    for (final v in [...test.parameters, ...own]) {
      for (final reader in _readers[v] ?? const <BlockId>{}) {
        if (reader == test.id) continue;
        final arm = arms
            .where((arm) => _dominators.dominates(arm, reader))
            .firstOrNull;
        if (arm == null || own.contains(v)) return;
        if (!needed[arm]!.contains(v)) needed[arm]!.add(v);
      }
    }
    if ([yes, no].any((e) => e.arguments.any(own.contains))) return;
    // Another way into an arm has nothing to give it.
    if (arms.any(
      (arm) => needed[arm]!.isNotEmpty && _graph.incoming[arm]!.length != 1,
    )) {
      return;
    }
    _touched.addAll(changed);
    for (final MapEntry(key: arm, value: values) in needed.entries) {
      _added[arm] = {for (final v in values) v: ValueId(_next++)};
    }
    Edge full(Edge arm) =>
        Edge(arm.block, [...arm.arguments, ...needed[arm.block]!]);
    _edges[test.id] = {
      for (final arm in [yes, no]) arm.block: full(arm),
    };
    for (final MapEntry(key: from, value: arm) in decided.entries) {
      final edge = _graph.blocks[from]!.end.edges.firstWhere(
        (e) => e.block == test.id,
      );
      final given = Map.fromIterables(test.parameters, edge.arguments);
      _edges[from] = {
        test.id: Edge(arm.block, [
          for (final v in full(arm).arguments) given[v] ?? v,
        ]),
      };
    }
  }

  /// What the condition of [test] is on the way through [edge], if literals
  /// tell.
  bool? _holds(BasicBlock<MirOp> test, ValueId condition, Edge edge) {
    int? literal(ValueId v) => switch (_graph.ops[v]) {
      IntLiteral(:final value) => value,
      NullLiteral() => 0,
      _ => null,
    };
    final known = <ValueId, int?>{
      for (final (i, p) in test.parameters.indexed)
        p: literal(edge.arguments[i]),
    };
    int? read(ValueId v) => known.containsKey(v) ? known[v] : literal(v);
    for (final (id, op) in test.definitions) {
      known[id] = switch (op) {
        IntLiteral() || NullLiteral() => literal(id),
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
    return switch (read(condition)) {
      final n? => n != 0,
      null => null,
    };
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
            final edges = _edges[b.id];
            final end = edges == null
                ? b.end
                : b.end.mapEdges((e) => edges[e.block] ?? e);
            return BasicBlock(
              b.id,
              [...b.parameters, ...?_added[b.id]?.values],
              names.isEmpty
                  ? b.definitions
                  : [
                      for (final (id, op) in b.definitions)
                        (id, op.withInputs(use)),
                    ],
              names.isEmpty ? end : mapTransfer(end, use, (id) => id),
              cold: b.cold,
            );
          }(),
      ]),
    );
  }
}
