part of '../dartc_optimize.dart';

/// Calls a function once where another call before it had the same arguments
/// and nothing was written since. A call that reaches its handler supplied
/// no value. On its normal edge the call succeeded and cannot fail on a repeat.
MirFunction _shareCalls(MirFunction body) {
  final called = <Declaration>{};
  var again = false;
  for (final b in body.blocks) {
    if (!b.has(.call)) continue;
    for (final (_, op) in b.definitions) {
      if (op is StaticCall && _repeats(op)) again |= !called.add(op.target);
    }
  }
  if (!again) return body;
  final graph = _LoopGraph(body), dominators = body.dominators;
  final known = <BlockId, Map<Object, ValueId>>{};
  final aliases = <ValueId, ValueId>{};
  for (final id in dominators.order) {
    final before = [
      for (final b in graph.incoming[id] ?? const <BasicBlock<MirOp>>[])
        if (dominators.reaches(b.id))
          switch (b.end) {
            Catch(:final handler) when handler.block == id => null,
            _ => known[b.id],
          },
    ];
    final here = known[id] = {...?before.firstOrNull}
      ..removeWhere((call, v) => before.any((o) => o?[call] != v));
    final block = graph.blocks[id]!;
    for (final (v, op) in block.definitions) {
      if (!_repeats(op)) {
        if (op.effects.writes.isNotEmpty) here.clear();
      } else if (op is StaticCall) {
        final first = here.putIfAbsent(_callOf(op), () => v);
        if (first != v) aliases[v] = first;
      }
    }
  }
  if (aliases.isEmpty) return body;
  final blocks = [
    for (final b in body.blocks)
      if (b.end case Catch(:final call, :final next)
          when aliases.containsKey(call))
        b.changed(end: Jump(next))
      else
        b,
  ];
  return _substitute(
    body.withBlocks(_reachable(blocks)),
    {for (final v in aliases.keys) v: const []},
    body.valueLimit,
    aliases: aliases,
  );
}

/// The function and its arguments.
Object _callOf(StaticCall op) => (op.target, op.arguments.join(' '));
