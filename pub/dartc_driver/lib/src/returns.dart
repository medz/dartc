part of '../dartc_driver.dart';

bool _observesStorage(MirFunction body) => _hasOp(body, (op) {
  final Effects(:reads, :writes) = op.effects;
  return op is! StaticCall &&
      [
        ...reads,
        ...writes,
      ].any(const [MemoryKind.variables, MemoryKind.native].contains);
});

/// Propagates termination and storage effects from each returning callee to
/// its callers.
({Set<Declaration> total, Set<Declaration> pure}) _integerReturns(
  Iterable<MirFunction> functions,
) {
  bool allows(MirOp op) => op is StaticCall || !op.effects.calls;
  final dependencies = <Declaration, Set<Declaration>>{};
  final stateful = <Declaration>{};
  for (final body in functions) {
    final calls = {...body.callees}, id = body.declaration;
    if (body.blocks.any(
      (b) =>
          b.end is Unreachable ||
          b.end.edges.any((e) => e.block.index <= b.id.index) ||
          b.definitions.any((d) => !allows(d.$2)),
    )) {
      continue;
    }
    if (calls.remove(id) && !_boundedRecursion(body)) continue;
    if (_observesStorage(body)) stateful.add(id);
    dependencies[id] = calls;
  }
  final total = calleeOrder(dependencies.keys, (id) => dependencies[id]!);
  for (final next in total) {
    if (dependencies[next]!.any(stateful.contains)) stateful.add(next);
  }
  return (total: total, pure: total.difference(stateful));
}

/// Whether calls can nest without a limit given by the code. An indirect or
/// foreign call can enter every function whose address is taken.
bool _nestsWithoutLimit(Map<Declaration, MirFunction> bodies) {
  // Almost every program has a function that calls itself.
  if (bodies.values.any((body) => body.callees.contains(body.declaration))) {
    return true;
  }
  const unknown = Declaration(library: '', name: '');
  final entered = <Declaration>{}, indirect = <Declaration>{};
  for (final body in bodies.values) {
    for (final block in body.blocks) {
      for (final (_, op) in block.definitions) {
        if (op case FunctionOp(:final named)) entered.addAll(named);
        if (op.effects.calls && op.callees.isEmpty) {
          indirect.add(body.declaration);
        }
      }
    }
  }
  return calleeOrder(
        bodies.keys.followedBy(const [unknown]),
        (id) => id == unknown
            ? entered.where(bodies.containsKey)
            : [
                ...bodies[id]!.callees.where(bodies.containsKey),
                if (indirect.contains(id)) unknown,
              ],
      ).length <=
      bodies.length;
}

/// A pair of integer arguments has three possible orderings. If every
/// recursive call moves strictly in one direction, nesting is bounded by three.
bool _boundedRecursion(MirFunction body) {
  final tests = {
    for (final block in body.blocks)
      for (final (id, op) in block.definitions)
        if (op is IntLess) id: op,
  };
  final parameters = body.parameters;
  final pairs = {
    for (final test in tests.values)
      if (parameters.contains(test.left) &&
          parameters.contains(test.right) &&
          test.left != test.right)
        (test.left, test.right),
  };
  return pairs.any((pair) => _orderedCalls(body, tests, pair.$1, pair.$2));
}

bool _orderedCalls(
  MirFunction body,
  Map<ValueId, IntLess> tests,
  ValueId first,
  ValueId second,
) {
  final firstIndex = body.parameters.indexOf(first);
  final secondIndex = body.parameters.indexOf(second);
  final blocks = body.blockTable;
  var rises = true, falls = true;
  for (final order in const [-1, 0, 1]) {
    int? compare(ValueId left, ValueId right) {
      if (left == right) return 0;
      if (left == first && right == second) return order;
      if (left == second && right == first) return -order;
      return null;
    }

    final pending = [body.blocks.first.id], seen = <BlockId>{};
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (!seen.add(id)) continue;
      final block = blocks[id]!;
      for (final (_, op) in block.definitions) {
        if (op is! StaticCall || op.target != body.declaration) continue;
        final next = compare(
          op.arguments[firstIndex],
          op.arguments[secondIndex],
        );
        if (next == null) return false;
        rises = rises && next > order;
        falls = falls && next < order;
        if (!rises && !falls) return false;
      }
      if (block.end case Branch(:final condition, :final yes, :final no)) {
        final test = tests[condition];
        final sign = test == null ? null : compare(test.left, test.right);
        if (sign != null) {
          pending.add(sign < 0 ? yes.block : no.block);
          continue;
        }
      }
      for (final edge in block.end.edges) {
        pending.add(edge.block);
      }
    }
  }
  return true;
}
