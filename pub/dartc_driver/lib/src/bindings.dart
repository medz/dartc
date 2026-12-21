part of '../dartc_driver.dart';

extension _BindingPlan on ObjectPlan {
  int _initial(BindingWord word) =>
      word.bound ? 0 : _mir.initializers[word.getter]!.constant ?? 0;

  /// Freeze only scalar data. No source unit is retained by the emitter.
  _Bindings _bindingLayout(Iterable<MirFunction> bodies) {
    final offsets = <BindingWord, int>{};
    for (final word in bodies.expand((body) => body.bindingWords)) {
      offsets.putIfAbsent(word, () => 8 * offsets.length);
    }
    final data = ByteData(8 * offsets.length);
    offsets.forEach((word, at) => data.setInt64(at, _initial(word), .little));
    return _Bindings(offsets, data.buffer.asUint8List());
  }

  Map<Declaration, MirFunction> _localBodies(
    Declaration root,
    Map<Declaration, MirFunction> reached,
  ) {
    final scopes = scopeRegistrations(
      _mir.callbackCount == 0 ? reached : scopeCallbacks(root, reached),
    );
    final products = LeafInliner(scopes)
        .inlineProducts(root, maxValues: _maxMirValues);
    for (final MapEntry(:key, :value) in products.entries) {
      if (!identical(value, reached[key])) {
        _code._verifyMir(value, .libraryOptimization, structured: true);
      }
    }
    return _exposeMembers(products, closed: true);
  }

  Map<Declaration, MirFunction> _exposeMembers(
    Map<Declaration, MirFunction> bodies, {
    required bool closed,
  }) {
    final locals = LeafInliner(bodies).inlineMembers(
      closed: closed,
      maxValues: _maxMirValues,
      initialized: {
        for (final e in _mir.initializers.entries)
          if (e.value.constant != null) e.key,
      },
    );
    final private = _mir.classTags.values.toSet();
    final captures = closed ? _mir.captureTags.toSet() : const <int>{};
    locals.updateAll((id, body) {
      final local = promoteCaptures(body, captures, maxValues: _maxMirValues);
      final projected = !closed || _mir.generalTags == null
          ? local
          : projectGeneralWords(local, locals, (s) => _mir.constants[s]?.tag);
      final f = promotePrivateFields(projected, private);
      if (!identical(f, bodies[id])) {
        _code._verifyMir(f, .libraryOptimization, structured: true);
      }
      return f;
    });
    if (closed && _mir.generalTags != null) {
      final strings = LeafInliner(locals);
      locals.updateAll((_, body) {
        var available = _uncheckedStackBytes;
        final output = projectStringOutputs(
          strings.borrowSlices(body, maxValues: _maxMirValues),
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
    var candidates = _reachable(_functions, roots);
    // A handler omitted from MIR needs a proof on its original callee
    // graph. Inlining can erase the only call naming that obligation.
    if (_mir.guarded.any(candidates.containsKey)) {
      final total = _integerReturns(candidates.values).total;
      candidates.removeWhere(
        (id, _) => _mir.guarded.contains(id) && !total.contains(id),
      );
    }
    final guards = {..._mir.guarded, ..._mir.typedGuards};
    if (scope) {
      // An inlined handler still needs a stack bound from the command
      // entry. Measure the selected frames, including the copied code.
      if (guards.any(candidates.containsKey)) guards.add(roots.single);
      candidates = _localBodies(roots.single, candidates);
    }
    final selected = placeInstances(candidates);
    if (_mir.initializers.isEmpty && guards.isEmpty) return selected;
    final lazy = _mir.initializers.keys
        .where((d) => _mir.initializers[d]!.constant == null)
        .toSet();
    final bodies = _bindReads(selected, roots, lazy);
    for (final body in bodies.values) {
      if (!identical(body, selected[body.declaration])) {
        _code._verifyMir(body, .bindingAnalysis, structured: true);
      }
    }
    final frames = _IntegerFrames(bodies);
    late final total = _integerReturns(bodies.values).total;
    for (final id in _references(bodies, roots)) {
      final init = _mir.initializers[id];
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
    if (guards.any(bodies.containsKey)) {
      // A runtime allocation and a child call use the same caller frame,
      // but their own frames are never present at the same time.
      final bounded = _integerReturns(
        bodies.values,
        frame: frames.at,
        knownStackFrames: _mir.entry == null
            ? const {}
            : {
                ..._code._commandFrames(bodies.values),
                ..._code._assets.frames(assets, _code.target),
              },
      ).boundedStack;
      final unchecked = _references(
        bodies,
        roots.where((root) => !bounded.contains(root)),
      );
      bodies.removeWhere(
        (id, _) => guards.contains(id) && unchecked.contains(id),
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
      for (final word in observed)
        word: writes.contains(word) ? null : _initial(word),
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
          if (_mir.initializers[id]?.isFinal ?? false) id,
      },
      stackBytes: _uncheckedStackBytes,
      frameBytes: frames.of,
    );
    if (finalGetter != null) {
      final reentered = _mir.initializers[finalGetter]!;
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

  Never _refuse(BindingInitializer init, String reason) => throw SsaRefusal(
    reason,
    (path: init.path, line: init.line, column: init.column),
  );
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
  final Uint8List bytes,
) {
  // A single initialized word would back a whole writable Mach-O page.
  // A closed command can instead write its constants once, before Dart
  // runs. Allow two instructions for the address and at most four moves
  // and one store per word. All offsets then fit an unsigned STR offset.
  (DataFragment?, ByteData?) commandData(Target target, _Arguments mode) {
    if (bytes.every((b) => b == 0)) return (null, null);
    if (mode != .direct &&
        target.system == .macos &&
        4 * (2 + 5 * offsets.length) < macho.pageBytes) {
      return (null, ByteData.sublistView(bytes));
    }
    // Backed words precede zero-fill. The next symbol may be the heap,
    // addressed by a single ADRP on Mach-O. Its page unit is 4 KiB.
    final spacing = target == .macosArm64 ? aligned(bytes.length, 4096) : 0;
    return (storage(spacing: spacing), null);
  }

  DataFragment storage({int spacing = 0}) => DataFragment(
    bytes,
    const {},
    alignment: 8,
    spacing: spacing,
    writable: true,
  );
}
