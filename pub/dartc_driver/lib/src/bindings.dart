part of '../dartc_driver.dart';

extension _BindingPlan on ObjectPlan {
  /// Freeze only the words. No source unit is retained by the emitter. The
  /// traced ones come first, where the collector finds them.
  _Bindings _bindingLayout(Iterable<MirFunction> bodies) {
    final words = bodies.expand((body) => body.bindingWords).toSet();
    final ordered = [
      ...words.where((w) => w.traced),
      ...words.where((w) => !w.traced),
    ];
    return _Bindings(
      {for (final (i, word) in ordered.indexed) word: 8 * i},
      [
        for (final (:getter, :lane, traced: _) in ordered)
          _mir.variables[getter]?.initial?[lane] ?? (bits: 0, reference: null),
      ],
    );
  }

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
      initialized: {
        for (final e in _mir.variables.entries)
          if (e.value.initial != null) e.key,
      },
    );
    locals.updateAll((id, body) {
      final local = dissolveObjects(body, maxValues: _maxInlined);
      final f = _mir.generalTags == null
          ? local
          : projectGeneralWords(local, locals, (s) => _mir.constants[s]?.tag);
      if (!identical(f, bodies[id])) {
        _code._verifyMir(f, .libraryOptimization, structured: true);
      }
      return f;
    });
    if (_mir.generalTags != null) {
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

  Map<Declaration, MirFunction> _select(
    Iterable<Declaration> roots, {
    bool scope = false,
    AssetDemands? assets,
  }) {
    final throws = Throws(_reachable(_functions, roots));
    var candidates = _reachable(
      throws.settle(_mir.failures, readsTraces: _mir.readsTraces),
      roots,
    );
    if (scope) candidates = _localBodies(roots.single, candidates);
    final selected = placeInstances(candidates, _mir.layouts);
    if (_mir.variables.isEmpty) return selected;
    final lazy = {
      for (final MapEntry(:key, :value) in _mir.variables.entries)
        if (value.initial == null) key: value.single,
    };
    final bodies = _bindReads(selected, roots, lazy);
    // The caller refuses a getter that has no body.
    final built = lazy.keys.where(bodies.containsKey).toSet();
    for (final id in _references(bodies, roots).where(built.contains)) {
      final init = _mir.variables[id]!;
      if (init.isFinal) _bindOnce(id, init, bodies);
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
  void _bindOnce(
    Declaration getter,
    LibraryVariable init,
    Map<Declaration, MirFunction> bodies,
  ) {
    final body = bodies[getter]!;
    if (_references(bodies, body.callees).contains(getter)) {
      return;
    }
    bodies[getter] = _pruneIntegerBranches(
      body.withBlocks([
        body.blocks.first,
        for (final b in body.blocks.skip(1))
          BasicBlock(
            b.id,
            b.parameters,
            [
              for (final (id, op) in b.definitions)
                (
                  id,
                  op is ReadBinding && op.word == init.given
                      ? IntLiteral(0)
                      : op,
                ),
            ],
            b.end,
            cold: b.cold,
          ),
      ]),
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
        4 * (2 + 5 * offsets.length) < dataPageBytes(target)) {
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
