part of '../dartc_driver.dart';

extension _BindingPlan on ObjectPlan {
  Map<Declaration, MirFunction> _localBodies(
    Declaration root,
    Map<Declaration, MirFunction> reached,
  ) {
    final products = LeafInliner(reached)
        .inlineProducts(root, maxValues: _maxInlined);
    for (final MapEntry(:key, :value) in products.entries) {
      if (!identical(value, reached[key])) {
        _code._verifyMir(value, .libraryOptimization, structured: true);
      }
    }
    return _exposeMembers(products);
  }

  Map<Declaration, MirFunction> _exposeMembers(
    Map<Declaration, MirFunction> bodies,
  ) {
    final locals = LeafInliner(bodies).inlineMembers(
      maxValues: _maxInlined,
      initialized: _front.initial.keys.toSet(),
    );
    locals.updateAll((id, body) {
      final local = dissolveObjects(body, maxValues: _maxInlined);
      final f = _front.generalTags == null
          ? local
          : projectGeneralWords(local, locals, (s) => _front.constants[s]?.tag);
      if (!identical(f, bodies[id])) {
        _code._verifyMir(f, .libraryOptimization, structured: true);
      }
      return f.atRest;
    });
    if (_front.generalTags != null) {
      locals.updateAll((_, body) {
        var available = _frameStorage;
        final output = projectStringOutputs(
          body,
          locals,
          reserve: (text) {
            final size = textFrameBytes(text);
            if (size > available) return false;
            available -= size;
            return true;
          },
        );
        if (!identical(output, body)) {
          _code._verifyMir(output, .libraryOptimization, structured: true);
        }
        return output;
      });
    }
    return locals;
  }

  /// What [roots] reach, without the functions that others can stand for.
  Map<Declaration, MirFunction> _united(Iterable<Declaration> roots) {
    if (!_code.simplifies) return _reachable(_functions, roots);
    final features = _front.features;
    return uniteEqual(
      _functions,
      _calleesFirst(_functions, roots.where(_functions.containsKey)),
      roots: roots,
      known: {
        for (final id in _functions.keys)
          if (id.library == 'dartc:runtime') id,
        integerString,
        floatingString,
        ..._front.lazy.keys,
        ..._front.failures.keys,
        ..._front.entries.keys,
      },
      home: (id) => features?[id],
    );
  }

  Map<Declaration, MirFunction> _select(
    Iterable<Declaration> roots, {
    bool scope = false,
  }) {
    final throws = Throws(_united(roots));
    _functions.clear();
    var candidates = _reachable(
      throws.settle(_front.failures, readsTraces: _front.readsTraces),
      roots,
    );
    for (final MapEntry(key: id, value: body) in candidates.entries) {
      _nameBody(id);
      _code._signatures?[id] = body.parameters.length;
    }
    if (scope) candidates = _localBodies(roots.single, candidates);
    final selected = placeInstances(candidates, _front.layouts);
    final lazy = _front.lazy.map(
      (id, variable) => MapEntry(id, variable.single),
    );
    if (lazy.isEmpty) return selected;
    final bodies = _bindReads(selected, roots, lazy);
    // The caller refuses a getter that has no body.
    final built = lazy.keys.where(bodies.containsKey).toSet();
    final recursive = _recursive(bodies);
    for (final id in built.difference(recursive)) {
      final init = _front.lazy[id]!;
      if (init.isFinal) bodies[id] = _bindOnce(bodies[id]!, init);
    }
    for (final body in bodies.values) {
      if (!identical(body, selected[body.declaration])) {
        _code._verifyMir(body, .bindingAnalysis, structured: true);
      }
    }
    return bodies;
  }

  /// An initializer that cannot read its own variable binds it only once.
  /// Otherwise the getter tests for that after the initializer.
  MirFunction _bindOnce(
    MirFunction body,
    ({BindingWord given, BindingWord? single, bool isFinal}) init,
  ) => _pruneIntegerBranches(
    body.withBlocks([
      body.blocks.first,
      for (final b in body.blocks.skip(1))
        b.changed(
          definitions: [
            for (final (id, op) in b.definitions)
              (
                id,
                op is ReadBinding && op.word == init.given ? IntLiteral(0) : op,
              ),
          ],
        ),
    ]),
  );
}

Set<Declaration> _references(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> roots,
) {
  final visited = <Declaration>{}, pending = roots.toList();
  while (pending.isNotEmpty) {
    final next = pending.removeLast();
    if (visited.add(next)) {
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

final class _Bindings(
  final Map<BindingWord, int> offsets,
  final List<({int bits, String? reference})> _words,
) {
  int get length => 8 * _words.length;

  List<RootWords> get roots => [
    if (offsets.keys.where((w) => w.traced).length case > 0 && final count)
      (symbol: bindingData, first: 0, count: count),
  ];

  /// Calls [each] with the offset of every word that is not zero.
  void forEachWord(
    void Function(int at, ({int bits, String? reference}) word) each,
  ) {
    for (final (i, word) in _words.indexed) {
      if (word.bits != 0 || word.reference != null) each(8 * i, word);
    }
  }

  bool get _areZero => _words.every((w) => w.bits == 0 && w.reference == null);

  // A single initialized word would back a whole writable Mach-O page.
  // A closed command can instead write its constants once, before Dart
  // runs. Allow two instructions for the address and at most four moves
  // and one store per word. All offsets then fit an unsigned STR offset.
  // Each isolate copies what it starts with.
  (DataFragment?, _Bindings?) commandData(
    Target target,
    _Arguments mode, {
    required bool isCopied,
  }) {
    if (isCopied) return (template, null);
    if (_areZero) return (null, null);
    if (mode != .direct &&
        target.kernel == .darwin &&
        4 * (2 + 5 * offsets.length) < platformOf(target).pageBytes) {
      return (null, this);
    }
    // Backed words precede zero-fill. The next symbol may be the heap,
    // addressed by a single ADRP on Mach-O. Its page unit is 4 KiB.
    final spacing = target.kernel == .darwin && target.architecture == .arm64
        ? aligned(length, 4096)
        : 0;
    return (storage(spacing: spacing), null);
  }

  /// What each isolate starts with, unless that is only zeros.
  DataFragment? get template => _areZero ? null : storage(writable: false);

  DataFragment storage({int spacing = 0, bool writable = true}) {
    final data = ByteData(length);
    final references = <int, String>{};
    forEachWord((at, word) {
      data.setInt64(at, word.bits, .little);
      if (word.reference case final symbol?) references[at] = symbol;
    });
    return DataFragment(
      data.buffer.asUint8List(),
      references,
      alignment: 8,
      spacing: spacing,
      writable: writable,
    );
  }
}
