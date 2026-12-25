part of '../dartc_optimize.dart';

/// Leads each edge that decides the branch of the block it enters straight to
/// the arm that the branch takes. The arms get what other blocks read of that
/// block as parameters. The header of a loop stays the only way in.
MirFunction _passDecided(MirFunction body) {
  for (;;) {
    final straight = _straightToTests(_testsBehindJoins(_testsAtJoins(body)));
    final next = _Decided(straight).lead();
    if (identical(next, straight)) return straight;
    body = next;
  }
}

/// Moves a test that only an empty join leads to into the join. The end of a
/// function that was inlined is one, and its caller tests the result.
MirFunction _testsAtJoins(MirFunction body) {
  final moved = <BlockId, BasicBlock<MirOp>>{}, gone = <BlockId>{};
  for (final join in body.blocks.skip(1)) {
    if (join.definitions.isNotEmpty || join.parameters.isEmpty) continue;
    final passed = <BlockId>{};
    var last = join;
    while (last.definitions.isEmpty) {
      if (last.end case Jump(:final edge)
          when edge.arguments.isEmpty &&
              body.incoming[edge.block]!.length == 1) {
        passed.add(edge.block);
        last = body.blockTable[edge.block]!;
      } else {
        break;
      }
    }
    if (passed.isEmpty || last.end is! Branch) continue;
    gone.addAll(passed);
    moved[join.id] = join.changed(definitions: last.definitions, end: last.end);
  }
  if (moved.isEmpty) return body;
  return body.withBlocks([
    for (final b in body.blocks)
      if (!gone.contains(b.id)) moved[b.id] ?? b,
  ]);
}

/// Lets a join that computes the word of a test test it itself, where a way
/// into the join decides it. Others that lead to the test keep it.
MirFunction _testsBehindJoins(MirFunction body) {
  late final graph = _LoopGraph(body);
  final asking = <BlockId, BasicBlock<MirOp>>{};
  for (final join in body.blocks.skip(1)) {
    if (join.parameters.isEmpty ||
        join.definitions.isEmpty ||
        join.definitions.any((d) => d.$2 is! ScalarOp)) {
      continue;
    }
    if (join.end case Jump(edge: Edge(:final block, :final arguments))) {
      final test = body.blockTable[block]!;
      if (test.definitions.isNotEmpty || !_isReadOnlyThere(body, test)) {
        continue;
      }
      if (test.end case Branch(:final condition)) {
        final words = Map.fromIterables(test.parameters, arguments);
        final word = words[condition] ?? condition;
        if (body.incoming[join.id]!.any(
          (from) => from.end.edges.any(
            (e) => e.block == join.id && _knownOn(e, graph, join, word) != null,
          ),
        )) {
          asking[join.id] = join.changed(
            end: mapTransfer(test.end, (v) => words[v] ?? v),
          );
        }
      }
    }
  }
  return asking.isEmpty
      ? body
      : body.withBlocks(
          _reachable([for (final b in body.blocks) asking[b.id] ?? b]),
        );
}

bool _isHeader(MirFunction body, BasicBlock<MirOp> block) =>
    body.incoming[block.id]!.any((b) => b.id.index >= block.id.index);

/// Whether [block] is no loop's header and no other reads its parameters.
bool _isReadOnlyThere(MirFunction body, BasicBlock<MirOp> block) =>
    !_isHeader(body, block) &&
    !block.parameters.any(
      (v) => body.readers[v]?.any((reader) => reader != block.id) ?? false,
    );

/// Leads the ways into a block that only passes its parameters on to a test
/// straight to that, where each can tell what it decides. The header of a loop
/// keeps the block in front of it.
MirFunction _straightToTests(MirFunction body) {
  final passing = <BlockId, BasicBlock<MirOp>>{};
  for (final b in body.blocks.skip(1).toList().reversed) {
    if (b.definitions.isNotEmpty || b.parameters.isEmpty) continue;
    if (b.end case Jump(:final edge)) {
      final next = body.blockTable[edge.block]!;
      if ((next.end is Branch || passing.containsKey(next.id)) &&
          _isReadOnlyThere(body, b) &&
          !_isHeader(body, next) &&
          body.incoming[b.id]!.every((from) => from.end is! Catch)) {
        passing[b.id] = b;
      }
    }
  }
  if (passing.isEmpty) return body;
  Edge straight(Edge edge) {
    final b = passing[edge.block];
    if (b == null) return edge;
    final words = Map.fromIterables(b.parameters, edge.arguments);
    final next = b.end.edges.single;
    return straight(Edge(next.block, next.arguments.map((v) => words[v] ?? v)));
  }

  return body.withBlocks([
    for (final b in body.blocks)
      if (!passing.containsKey(b.id)) b.changed(end: b.end.mapEdges(straight)),
  ]);
}

final class _Decided(final MirFunction _body) {
  late final _graph = _LoopGraph(_body);
  late final _dominators = _body.dominators;
  late final _values = _Slots(_body);

  /// The arms that only a comparison leads to, and whether it holds there.
  late final _taken = _findTaken();

  /// Blocks of this round. What one test changes no other may.
  final _touched = <BlockId>{};

  /// What ways lead to from now on. Blocks can share an edge, so a way is one
  /// together with the block that it leaves.
  final _edges = <(BlockId, Edge), Edge>{};

  /// The parameters of a test that its arms get as well.
  final _added = <BlockId, List<ValueId>>{};

  /// What a test and the block behind both its arms define from now on.
  final _defined = <BlockId, List<(ValueId, MirOp)>>{};

  Map<Object, List<(BlockId, bool)>> _findTaken() {
    final taken = <Object, List<(BlockId, bool)>>{};
    for (final b in _body.blocks) {
      if (b.end case Branch(:final condition, :final yes, :final no)
          when yes.block != no.block) {
        for (final (arm, holds) in [(yes.block, true), (no.block, false)]) {
          if (_graph.incoming[arm]!.length == 1) {
            (taken[_comparisonOf(_graph, condition)] ??= []).add((arm, holds));
          }
        }
      }
    }
    return taken;
  }

  MirFunction lead() {
    for (final test in _body.blocks.skip(1)) {
      if (test.end case Branch(:final condition, :final yes, :final no)) {
        _lead(test, condition, yes, no);
      }
    }
    return _edges.isEmpty ? _body : _rewritten();
  }

  void _lead(BasicBlock<MirOp> test, ValueId condition, Edge yes, Edge no) {
    if (_isHeader(_body, test)) return;
    final before = _graph.incoming[test.id]!;
    final comparison = _comparisonOf(_graph, condition);
    Map<(BlockId, Edge), Edge>? decided;
    for (final b in before) {
      // Nothing but a caught call may enter its handler.
      if (b.end is Catch) continue;
      for (final edge in b.end.edges) {
        if (edge.block != test.id) continue;
        if (_holds(test, condition, comparison, b, edge) case final holds?) {
          (decided ??= {})[(b.id, edge)] = holds ? yes : no;
        }
      }
    }
    if (decided == null) return;
    final arms = {yes.block, no.block};
    final (:kept, :sunk, :read) = _sink(test, arms);
    if (kept.any((d) => d.$2 is! ScalarOp)) return;
    final changed = {
      test.id,
      ...arms,
      ...sunk.keys,
      for (final b in before)
        if (b.end.edges.any((e) => decided!.containsKey((b.id, e)))) b.id,
    };
    if (changed.any(_touched.contains)) return;
    final own = {for (final (v, _) in kept) v};
    if (own.any(read.contains) ||
        [yes, no].any((e) => e.arguments.any(own.contains))) {
      return;
    }
    _touched.addAll(changed);
    _defined[test.id] = kept;
    for (final MapEntry(key: reader, value: moved) in sunk.entries) {
      _defined[reader] = [...moved, ..._graph.blocks[reader]!.definitions];
    }
    final given = test.parameters.where(read.contains).toList()
      ..forEach(_values.add);
    for (final arm in arms) {
      // What a way around the test leads to reads nothing of it.
      if (!_dominators.dominates(test.id, arm)) continue;
      _added[arm] = given;
      for (final from in _graph.incoming[arm]!) {
        for (final edge in from.end.edges.where((e) => e.block == arm)) {
          _edges[(from.id, edge)] = Edge(arm, [...edge.arguments, ...given]);
        }
      }
    }
    for (final MapEntry(key: way, value: arm) in decided.entries) {
      final words = Map.fromIterables(test.parameters, way.$2.arguments);
      _edges[way] = Edge(arm.block, [
        for (final v in (_edges[(test.id, arm)] ?? arm).arguments)
          words[v] ?? v,
      ]);
    }
  }

  /// Splits the definitions of [test] into those that it needs to test and
  /// those that others can make: the block behind both [arms], or the only one
  /// that reads a word. Tells what of the test others then read.
  ({
    List<(ValueId, MirOp)> kept,
    Map<BlockId, List<(ValueId, MirOp)>> sunk,
    Set<ValueId> read,
  })
  _sink(BasicBlock<MirOp> test, Set<BlockId> arms) {
    final inner = [
      for (final arm in arms)
        if (_isPlain(test, arm)) _graph.blocks[arm]!,
    ];
    final behind = {
      for (final arm in arms) arm,
      for (final b in inner) (b.end as Jump).edge.block,
    }.difference({for (final b in inner) b.id}).singleOrNull;
    final from = {test.id, for (final b in inner) b.id};
    final join =
        behind != null &&
            _graph.incoming[behind]!.every((b) => from.contains(b.id))
        ? behind
        : null;
    final tested = {...test.end.inputs};
    final readers = {
      for (final v in _Slots.definedBy(test))
        v: {...?_body.readers[v]}..remove(test.id),
    };
    final kept = <(ValueId, MirOp)>[];
    final sunk = <BlockId, List<(ValueId, MirOp)>>{};
    for (final d in test.definitions.reversed) {
      final (v, op) = d;
      final reader = switch (readers[v]!) {
        _ when tested.contains(v) => null,
        final all when join != null && !all.any(from.contains) => join,
        final all when op is ScalarOp && all.length == 1 =>
          _isOnTheWay(test.id, all.single) ? all.single : null,
        _ => null,
      };
      if (reader == null) {
        kept.add(d);
        tested.addAll(op.inputs);
      } else {
        (sunk[reader] ??= []).add(d);
        for (final input in op.inputs) {
          readers[input]?.add(reader);
        }
      }
    }
    return (
      kept: kept.reversed.toList(),
      sunk: sunk.map((b, all) => MapEntry(b, all.reversed.toList())),
      read: {
        for (final MapEntry(key: v, value: all) in readers.entries)
          if (all.isNotEmpty) v,
      },
    );
  }

  /// Whether [reader] is in no loop that [test] is not in.
  bool _isOnTheWay(BlockId test, BlockId reader) =>
      _dominators.around(reader).every(_dominators.around(test).contains);

  /// Whether [arm] only computes words between [test] and a jump.
  bool _isPlain(BasicBlock<MirOp> test, BlockId arm) {
    final block = _graph.blocks[arm]!;
    return block.end is Jump &&
        block.definitions.every((d) => d.$2 is ScalarOp) &&
        _graph.incoming[arm]!.every((b) => b.id == test.id);
  }

  /// Whether the condition of [test] holds on the way through [edge], if
  /// literals tell or [before] is behind the same comparison.
  bool? _holds(
    BasicBlock<MirOp> test,
    ValueId condition,
    Object comparison,
    BasicBlock<MirOp> before,
    Edge edge,
  ) {
    if (before.end case Branch(condition: final earlier, :final yes, :final no)
        when yes.block != no.block &&
            _comparisonOf(_graph, earlier) == comparison) {
      return edge == yes;
    }
    for (final (arm, holds)
        in _taken[comparison] ?? const <(BlockId, bool)>[]) {
      if (_dominators.dominates(arm, before.id)) return holds;
    }
    final word = _knownOn(edge, _graph, test, condition);
    return word == null ? null : word != 0;
  }

  /// Blocks that no test changes and that read nothing of one stay.
  MirFunction _rewritten() {
    final changed = {
      ..._added.keys,
      ..._defined.keys,
      for (final (from, _) in _edges.keys) from,
      for (final v in _values.all) ...?_body.readers[v],
    };
    return _values.settle([
      for (final b in _body.blocks) changed.contains(b.id) ? _renamed(b) : b,
    ]);
  }

  BasicBlock<MirOp> _renamed(BasicBlock<MirOp> b) {
    final added = _added[b.id] ?? const [];
    final led = b.changed(
      parameters: [...b.parameters, ...added],
      definitions: _defined[b.id],
      end: b.end.mapEdges((e) => _edges[(b.id, e)] ?? e),
    );
    final names = _Names(_values)
      ..keep(_Slots.definedBy(b))
      ..rename(added);
    return names.block(
      b.id,
      led.parameters.map(names.use),
      [led],
      (use) => mapTransfer(led.end, use),
      cold: b.cold,
    );
  }
}

/// What is the same for each computation of the word [v]. The number of a
/// literal is no name of a value.
Object _comparisonOf(_LoopGraph graph, ValueId v) => switch (graph.ops[v]) {
  BinaryWord(:final form, :final left, :final right) => (
    form,
    left,
    _literalOf(graph, right) ?? (right,),
  ),
  IsNull(:final value) => (IsNull, value),
  _ => v,
};

int? _literalOf(_LoopGraph graph, ValueId v) => switch (graph.ops[v]) {
  IntLiteral(:final value) => value,
  NullLiteral() => 0,
  _ => null,
};

/// The word [v] behind the definitions of [test] on the way through [edge].
int? _knownOn(Edge edge, _LoopGraph graph, BasicBlock<MirOp> test, ValueId v) {
  if (test.definitions.isEmpty) {
    final at = test.parameters.indexOf(v);
    return _literalOf(graph, at < 0 ? v : edge.arguments[at]);
  }
  return _known(
    graph,
    test,
    v,
    {},
    given: Map.fromIterables(test.parameters, edge.arguments),
  );
}

/// The word [v] behind the definitions of [test], if [known], literals and
/// the arguments [given] for parameters tell. [known] learns what they define.
int? _known(
  _LoopGraph graph,
  BasicBlock<MirOp> test,
  ValueId v,
  Map<ValueId, int?> known, {
  Map<ValueId, ValueId> given = const {},
}) {
  int? read(ValueId v) =>
      known.containsKey(v) ? known[v] : _literalOf(graph, given[v] ?? v);
  for (final (id, op) in test.definitions) {
    known[id] = switch (op) {
      IntLiteral() || NullLiteral() => _literalOf(graph, id),
      IsNull(:final value) => switch (graph.ops[given[value] ?? value]) {
        ConstantReference() || NewInstance() => 0,
        _ => switch (read(value)) {
          final n? => n == 0 ? 1 : 0,
          null => null,
        },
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
