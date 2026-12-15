part of '../dartc_driver.dart';

// The target's allowance for a chain of unchecked integer frames.
const _uncheckedStackBytes = 4096;

int _nativeFrame(MirFunction body, [HeapCalls calls = noHeapCalls]) =>
    wordServiceFrameBound(
      body.lower(
        heapCalls: calls,
        literal: (_) => '',
        symbol: (_) => '',
        bindings: {for (final word in body.bindingWords) word: 0},
      ),
    );

final class _IntegerFrames(
  final Map<Declaration, MirFunction> bodies, {
  final Map<Declaration, MirOp> constants = const {},
}) {
  final _frames = <Declaration, int>{};
  late final _inliner = LeafInliner(bodies);

  late final _calls = _heapCalls(bodies);

  int service(Declaration id) => _heapCallBytes(bodies[id]!, _heapFrames);
  int of(Declaration id) => own(id) + service(id);

  int own(Declaration id) => _frames.putIfAbsent(id, () {
    final body = bodies[id]!;
    final plain = _nativeFrame(body, _calls);
    final optimized = _nativeFrame(
      _inliner
          .inline(body, maxValues: _maxMirValues)
          .foldCalls(constants)
          .optimize(),
      _calls,
    );
    return plain > optimized ? plain : optimized;
  });
}

final _heapFrames = _heapFrameBounds(mixed: false);

extension _BindingPlan on ObjectPlan {
  Map<Declaration, MirFunction> _localBodies(
    Declaration root,
    Map<Declaration, MirFunction> reached,
  ) {
    final scopes = scopeRegistrations(reached);
    final locals = LeafInliner(scopes)
        .inlineProducts(root, maxValues: _maxMirValues);
    for (final f in locals.values) {
      if (!identical(f, reached[f.declaration])) {
        _code._verifyMir(f, .libraryOptimization, structured: true);
      }
    }
    return locals;
  }

  Map<Declaration, MirFunction> _select(
    Iterable<Declaration> roots, {
    bool scope = false,
  }) {
    var candidates = _reachable(_functions, roots);
    if (scope) candidates = _localBodies(roots.single, candidates);
    final selected = placeInstances(candidates);
    if (_initializers.isEmpty && _guards.isEmpty && _typedGuards.isEmpty) {
      return selected;
    }
    final lazy = _initializers.keys
        .where((d) => !_initializers[d]!.startsAtZero)
        .toSet();
    final bodies = _bindReads(selected, roots, lazy);
    for (final body in bodies.values) {
      if (!identical(body, selected[body.declaration])) {
        _code._verifyMir(body, .bindingAnalysis, structured: true);
      }
    }
    final frames = _IntegerFrames(bodies);
    final hasGuards = _guards.any(bodies.containsKey);
    final (:total, :boundedStack, pure: _) = _integerReturns(
      bodies.values,
      frameBytes: hasGuards ? frames.own : null,
      serviceFrames: hasGuards ? frames.service : null,
    );
    for (final id in _references(bodies, roots)) {
      final init = _initializers[id];
      if (init == null || total.contains(id)) continue;
      final reached = _references(bodies, [id]);
      if (reached.any(
        (d) =>
            !(bodies[d]?.blocks.every(
                  (b) => b.definitions.every(
                    (value) => isNonthrowingScalarOp(value.$2),
                  ),
                ) ??
                false),
      )) {
        _refuse(
          init,
          'initializer of ${init.name} outside nonthrowing integer MIR',
        );
      }
      _checkReentry(id, init, bodies, roots, reached, lazy, frames);
    }
    if (hasGuards) {
      final unchecked = _references(
        bodies,
        roots.where((root) => !boundedStack.contains(root)),
      );
      bodies.removeWhere(
        (id, _) => _guards.contains(id) && unchecked.contains(id),
      );
    }
    if (_typedGuards.any(bodies.containsKey)) {
      // A closed command's console hook cannot be called when it remains null.
      // Analyze the live call edges, but count frames in both emission modes.
      final constants = entry == null
          ? const <Declaration, MirOp>{}
          : constantServiceResults(_references(bodies, roots));
      // A runtime allocation and a child call use the same caller frame,
      // but their own frames are never present at the same time.
      final guarded = _IntegerFrames(bodies, constants: constants);
      final bounded = _integerReturns(
        bodies.values.map((body) => body.foldCalls(constants)),
        frameBytes: guarded.own,
        serviceFrames: guarded.service,
        knownStackFrames: entry == null ? const {} : _commandServiceFrames,
      ).boundedStack;
      final unchecked = _references(
        bodies,
        roots.where((root) => !bounded.contains(root)),
      );
      bodies.removeWhere(
        (id, _) => _typedGuards.contains(id) && unchecked.contains(id),
      );
    }
    return bodies;
  }

  void _checkReentry(
    Declaration getter,
    BindingInitializer init,
    Map<Declaration, MirFunction> bodies,
    Iterable<Declaration> roots,
    Set<Declaration> reached,
    Set<Declaration> lazy,
    _IntegerFrames frames,
  ) {
    final before = _references(bodies, roots, stopBefore: getter);
    final observed = <BindingWord>{};
    for (final id in reached) {
      // A summary can read the bound flag and the stored value directly.
      if (lazy.contains(id)) {
        observed.add((getter: id, bound: true));
        observed.add((getter: id, bound: false));
      }
      for (final block in bodies[id]!.blocks) {
        for (final (_, op) in block.definitions) {
          if (op case ReadBinding(:final word)) observed.add(word);
        }
      }
    }
    final writes = <BindingWord>{};
    for (final id in before) {
      final body = bodies[id];
      if (body == null) continue;
      for (final block in body.blocks) {
        for (final (_, op) in block.definitions) {
          if (op case WriteBinding(:final word) when observed.contains(word)) {
            writes.add(word);
          }
        }
      }
    }
    final words = <BindingWord, int?>{
      for (final word in observed) word: writes.contains(word) ? null : 0,
      (getter: getter, bound: true): 0,
    };
    final (:reason, :finalGetter) = _checkInitializer(
      getter,
      bodies,
      reached,
      words,
      lazy: lazy,
      finals: {
        for (final id in reached)
          if (_initializers[id]?.isFinal ?? false) id,
      },
      stackBytes: _uncheckedStackBytes,
      frameBytes: frames.of,
    );
    if (finalGetter != null) {
      final reentered = _initializers[finalGetter]!;
      _refuse(
        reentered,
        'reentrant initialization of final variable ${reentered.name}',
      );
    }
    if (reason != .returns) {
      final limit = reason == .exceedsStack
          ? ' within $_uncheckedStackBytes bytes of native stack'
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
