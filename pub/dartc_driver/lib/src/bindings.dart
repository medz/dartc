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
      },
      home: (id) => features?[id],
    );
  }

  Map<Declaration, MirFunction> _select(Iterable<Declaration> roots) {
    final throws = Throws(_united(roots));
    _functions.clear();
    final candidates = _reachable(
      throws.settle(_front.failures, readsTraces: _front.readsTraces),
      roots,
    );
    // Many functions were united or changed, and the old ones are dead.
    collectNext();
    for (final MapEntry(key: id, value: body) in candidates.entries) {
      _nameBody(id);
      _code._signatures?[id] = body.parameters.length;
    }
    final selected = placeInstances(candidates, _front.layouts);
    final lazy = _front.lazy;
    if (lazy.isEmpty) return selected;
    if (_code.simplifies) {
      final fields = <Declaration>{
        for (final MapEntry(key: id, value: init) in lazy.entries)
          if (init.isFinal && init.single == init.given && init.given.traced)
            if (selected[id] case final body?
                when body.has(.object) &&
                    _onlyFields(_bindOnce(body, init), init.given))
              id,
      };
      if (fields.isNotEmpty) _code._spreadFields(selected, fields, roots);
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
          for (final b in body.blocks.skip(1))
            b.changed(
              definitions: [
                for (final (id, op) in b.definitions)
                  (
                    id,
                    op is ReadBinding && op.word == init.given
                        ? IntLiteral(0)
                        : op,
                  ),
              ],
            ),
        ]),
      );
}

/// What the functions that [bodyOf] has lead to from [roots].
Set<Declaration> _references(
  MirFunction? Function(Declaration) bodyOf,
  Iterable<Declaration> roots,
) {
  final visited = <Declaration>{}, pending = roots.toList();
  while (pending.isNotEmpty) {
    final next = pending.removeLast();
    if (visited.add(next)) {
      pending.addAll(bodyOf(next)?.callees ?? const []);
    }
  }
  return visited;
}

Map<Declaration, MirFunction> _reachable(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> roots,
) {
  final reached = _references((id) => bodies[id], roots);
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

/// The only thing that computing the initializer can do is make one
/// object with zero words. In particular it cannot call the getter, even
/// when reporting a late initialization error would be recursive.
bool _onlyFields(MirFunction body, BindingWord word) {
  ValueId? object;
  var stored = false;
  for (final b in body.blocks) {
    if (b != body.blocks.first && b.end is! Jump && b.end is! Return) {
      return false;
    }
    for (final (v, op) in b.definitions) {
      switch (op) {
        case ReadBinding() when op.word == word:
        case IntLiteral(value: 0):
          break;
        case NewInstance() when object == null:
          object = v;
        case WriteField(reference: false) when op.receiver == object:
          if (body.operations[op.value] case IntLiteral(value: 0)) continue;
          return false;
        case WriteBinding() when op.word == word && op.value == object:
          stored = true;
        default:
          return false;
      }
    }
  }
  return stored;
}

extension on _Codegen {
  /// A final variable whose object is only ever used as a receiver of field
  /// accesses can hold those words itself. They are zero at isolate start.
  void _spreadFields(
    Map<Declaration, MirFunction> bodies,
    Set<Declaration> candidates,
    Iterable<Declaration> roots,
  ) {
    final exposed = {...roots};
    final callers = <MirFunction>[];
    for (final body in bodies.values) {
      if (!body.callees.any(candidates.contains)) continue;
      callers.add(body);
      void escapes(ValueId id) {
        if (body.operations[id] case StaticCall(:final target)) {
          exposed.add(target);
        }
      }

      for (final b in body.blocks) {
        for (final (id, op) in b.definitions) {
          if (op is FunctionOp) exposed.addAll(op.named);
          if (op is FieldAccess && !op.reference) {
            if (op is WriteField) escapes(op.value);
          } else {
            for (final v in op.inputs) {
              escapes(v);
            }
          }
          if (b.catches(id)) escapes(id);
        }
        for (final v in b.end.inputs) {
          escapes(v);
        }
      }
    }
    final fields = candidates.difference(exposed);
    if (fields.isEmpty) return;
    for (final body in callers) {
      if (!body.callees.any(fields.contains)) continue;
      MirOp field(ValueId id, MirOp op) {
        if (op is StaticCall && fields.contains(op.target)) {
          return NullLiteral();
        }
        if (op is FieldAccess) {
          if (body.operations[op.receiver] case StaticCall(:final target)
              when fields.contains(target)) {
            final word = BindingWord(target, op.field, traced: false);
            return op is WriteField
                ? WriteBinding(word, op.value)
                : ReadBinding(word);
          }
        }
        return op;
      }

      final next = body.withBlocks(
        pruneScalars([for (final b in body.blocks) b.replacing(field)]),
      );
      _verifyMir(next, .bindingAnalysis, structured: true);
      bodies[body.declaration] = next;
    }
    bodies.removeWhere((id, _) => fields.contains(id));
  }
}
