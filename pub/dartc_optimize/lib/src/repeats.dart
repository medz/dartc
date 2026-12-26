part of '../dartc_optimize.dart';

/// Calls a function once where another call before it had the same arguments
/// and nothing was written since. What a loop repeats is called again.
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
        if (dominators.reaches(b.id)) known[b.id],
    ];
    final here = known[id] = {...?before.firstOrNull}
      ..removeWhere((call, v) => before.any((o) => o?[call] != v));
    final block = graph.blocks[id]!;
    for (final (v, op) in block.definitions) {
      if (!_repeats(op)) {
        if (op.effects.writes.isNotEmpty) here.clear();
      } else if (op is StaticCall && !block.catches(v)) {
        final first = here.putIfAbsent(_callOf(op), () => v);
        if (first != v) aliases[v] = first;
      }
    }
  }
  if (aliases.isEmpty) return body;
  return _substitute(
    body,
    {for (final v in aliases.keys) v: const []},
    body.valueLimit,
    aliases: aliases,
  );
}

/// The function and its arguments.
Object _callOf(StaticCall op) => (op.target, op.arguments.join(' '));
