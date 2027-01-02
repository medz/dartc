part of '../dartc_driver.dart';

extension _BindingPlan on ObjectPlan {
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
        ..._code._heapless,
      },
      home: (id) => features?[id],
    );
  }

  /// The bodies that [roots] reach. If one of these is the [start] of the whole
  /// program, some variables get their values there.
  Map<Declaration, MirFunction> _select(
    Iterable<Declaration> roots, {
    Declaration? start,
  }) {
    final heapless = _heaplessFunctions(_functions, _front);
    _code
      .._heapless = heapless.all
      .._ofThreads = heapless.ofThreads
      .._marked = {..._front.heapless.keys};
    final throws = Throws(_united(roots));
    _functions.clear();
    final candidates = _reachable(
      throws.settle(
        _front.failures,
        readsTraces: _front.readsTraces,
        tracesErrors: _front.tracesErrors || tellsPlaces,
      ),
      roots,
    );
    // Many functions were united or changed, and the old ones are dead.
    collectNext();
    for (final MapEntry(key: id, value: body) in candidates.entries) {
      _nameBody(id);
      _code._signatures?[id] = body.parameters.length;
    }
    final selected = placeInstances(candidates, _front.layouts);
    var lazy = _front.lazy;
    if (lazy.isEmpty) return selected;
    if (start != null && _code.simplifies) {
      final made = _makeFirst(selected, start);
      if (made.isNotEmpty) {
        lazy = {
          for (final e in lazy.entries)
            if (!made.contains(e.key)) e.key: e.value,
        };
        if (lazy.isEmpty) return selected;
      }
    }
    final bodies = _bindReads(selected, roots, lazy);
    // The caller refuses a getter that has no body.
    final built = lazy.keys.where(bodies.containsKey).toSet();
    final recursive = _recursive(bodies);
    for (final id in built.difference(recursive)) {
      final init = lazy[id]!;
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
  MirFunction _bindOnce(MirFunction body, LazyVariable init) =>
      _pruneIntegerBranches(
        body.withBlocks([
          body.blocks.first,
          ...body.blocks.skip(1).map((b) => _unbound(b, init)),
        ]),
      );

  /// What is left of the getter [body] where its variable has no value yet.
  MirFunction _whereUnbound(MirFunction body, LazyVariable init) =>
      _pruneIntegerBranches(
        body.withBlocks(body.blocks.map((b) => _unbound(b, init))),
      );

  BasicBlock<MirOp> _unbound(BasicBlock<MirOp> block, LazyVariable init) =>
      block.replacing(
        (_, op) =>
            op is ReadBinding && op.word == init.given ? IntLiteral(0) : op,
      );
}

/// What the functions that have [calleesOf] them lead to from [roots].
Set<Declaration> _references(
  Iterable<Declaration>? Function(Declaration) calleesOf,
  Iterable<Declaration> roots,
) {
  final visited = <Declaration>{}, pending = roots.toList();
  while (pending.isNotEmpty) {
    final next = pending.removeLast();
    if (visited.add(next)) {
      pending.addAll(calleesOf(next) ?? const []);
    }
  }
  return visited;
}

Map<Declaration, MirFunction> _reachable(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> roots,
) {
  final reached = _references((id) => bodies[id]?.callees, roots);
  return {
    for (final e in bodies.entries)
      if (reached.contains(e.key)) e.key: e.value,
  };
}

final class _Bindings(
  final Map<BindingWord, int> offsets,
  final List<({int bits, String? reference})> _words, {

  /// How many of them the collector looks at.
  required final int traced,
}) {
  int get length => 8 * _words.length;

  List<RootWords> get roots => [
    if (traced > 0) (symbol: bindingData, first: 0, count: traced),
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
  // Each isolate copies what it starts with. What [isPlain] has the words in the
  // file even if all are zero, for a later program to change them.
  (DataFragment?, _Bindings?) commandData(
    Target target,
    _Arguments mode,
    IsolateLayout? isolates, {
    bool isPlain = false,
  }) {
    if (isolates != null) return (template(isolates, isPlain: isPlain), null);
    if (_areZero && !isPlain) return (null, null);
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

  /// What each isolate starts with, after the numbers of [isolates].
  DataFragment template(IsolateLayout isolates, {bool isPlain = false}) {
    final first = _areZero && !isPlain ? null : storage();
    final numbers = isolates.template(first?.bytes.length ?? 0);
    final start = numbers.lengthInBytes;
    return DataFragment(
      Uint8List.fromList([...numbers.buffer.asUint8List(), ...?first?.bytes]),
      {
        for (final MapEntry(key: at, value: symbol)
            in first?.references.entries ?? const <MapEntry<int, String>>[])
          start + at: symbol,
      },
      alignment: 8,
      writable: false,
    );
  }

  DataFragment storage({int spacing = 0}) {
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
      writable: true,
    );
  }
}
