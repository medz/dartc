part of '../dartc_driver.dart';

// The target owns this allowance for additional native frames below a getter.
// It is not a statement about the caller's remaining stack.
const _initializerStackBytes = 4096;

extension _BindingPlan on ObjectPlan {
  Map<Declaration, MirFunction> _select(Iterable<Declaration> roots) {
    final selected = _reachable(_functions, roots);
    if (_initializers.isEmpty && _guards.isEmpty) return selected;
    final lazy = _initializers.keys
        .where((d) => !_initializers[d]!.startsAtZero)
        .toSet();
    final bodies = _bindReads(selected, roots, lazy);
    final total = _integerReturns(bodies.values).total;
    for (final id in _references(bodies, roots)) {
      final init = _initializers[id];
      if (init == null || total.contains(id)) continue;
      final reached = _references(bodies, [id]);
      if (reached.any(
        (d) =>
            !(bodies[d]?.blocks.every(
                  (b) => b.definitions.every(
                    (value) => isIntegerOperation(value.$2),
                  ),
                ) ??
                false),
      )) {
        _refuse(
          init,
          'initializer of ${init.name} outside nonthrowing integer MIR',
        );
      }
      if (init.isFinal &&
          _references(bodies, bodies[id]!.callees).contains(id)) {
        _refuse(
          init,
          'reentrant initialization of final variable ${init.name}',
        );
      }
      _checkReentry(id, init, bodies, roots, reached, lazy);
    }
    bodies.removeWhere((id, _) => _guards.contains(id) && !total.contains(id));
    return bodies;
  }

  void _checkReentry(
    Declaration getter,
    BindingInitializer init,
    Map<Declaration, MirFunction> bodies,
    Iterable<Declaration> roots,
    Set<Declaration> reached,
    Set<Declaration> lazy,
  ) {
    final before = _references(bodies, roots, stopBefore: getter);
    final writes = <BindingWord>{};
    for (final id in before) {
      final body = bodies[id];
      if (body == null) continue;
      for (final block in body.blocks) {
        for (final (_, op) in block.definitions) {
          if (op is WriteBinding) writes.add(op.word);
        }
      }
    }
    final words = <BindingWord, int?>{
      for (final id in reached)
        for (final word in bodies[id]!.bindingWords)
          word: writes.contains(word) ? null : 0,
      (getter: getter, bound: true): 0,
    };
    final frames = <Declaration, int>{};
    final inliner = LeafInliner(bodies);
    final proof = _checkInitializer(
      getter,
      bodies,
      reached,
      words,
      lazy: lazy,
      stackBytes: _initializerStackBytes,
      frameBytes: (id) => frames.putIfAbsent(id, () {
        int frame(MirFunction body) => integerFrameBound(
          body
              .lower(bindings: {for (final word in body.bindingWords) word: 0})
              .valueLimit,
        );
        final body = bodies[id]!;
        final plain = frame(body);
        final optimized = frame(
          inliner.inline(body, maxValues: _maxMirValues).optimize(),
        );
        return plain > optimized ? plain : optimized;
      }),
    );
    if (proof != .returns) {
      final limit = proof == .exceedsStack
          ? ' within $_initializerStackBytes bytes of native stack'
          : '';
      _refuse(init, 'unproven recursion in initializer of ${init.name}$limit');
    }
  }

  Never _refuse(BindingInitializer init, String reason) {
    final message = 'Not supported yet: $reason.';
    if (refuseInitializer case final refuse?) refuse(init, message);
    throw UnsupportedError(
      '${init.path}:${init.line}:${init.column}: $message',
    );
  }
}

Set<Declaration> _references(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> roots, {
  Declaration? stopBefore,
}) {
  final visited = <Declaration>{}, pending = roots.toList();
  while (pending.isNotEmpty) {
    final next = pending.removeLast();
    if (next != stopBefore && visited.add(next)) {
      pending.addAll(bodies[next]?.callees ?? const []);
    }
  }
  return visited;
}

Map<Declaration, MirFunction> _reachable(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> roots,
) {
  final reached = _references(bodies, roots);
  return {
    for (final e in bodies.entries)
      if (reached.contains(e.key)) e.key: e.value,
  };
}

Map<BindingWord, int> _bindingLayout(Iterable<MirFunction> bodies) {
  final offsets = <BindingWord, int>{};
  for (final body in bodies) {
    for (final word in body.bindingWords) {
      offsets.putIfAbsent(word, () => 8 * offsets.length);
    }
  }
  return offsets;
}
