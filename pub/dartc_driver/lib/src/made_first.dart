part of '../dartc_driver.dart';

extension _MadeFirst on ObjectPlan {
  /// Makes the values of some variables before the program runs: those whose
  /// making reads and changes nothing else and cannot fail, so that no code can
  /// tell when it happened. A read of one is then no more than that, and does
  /// not ask first whether there is a value. Each isolate makes its own, and
  /// [root] is where the first one starts.
  ///
  /// Gives the getters of these variables.
  Set<Declaration> _makeFirst(
    Map<Declaration, MirFunction> bodies,
    Declaration root,
  ) {
    // What a part loads later is not there at the start. An isolate that lasts
    // as long as a call has no start of its own.
    if (_front.features != null ||
        _front.entries.values.any((e) => e.isolate == .fresh)) {
      return const {};
    }
    final starts = [root, if (_front.startsIsolates) ..._isolateStarts(bodies)];
    if (bodies.values.any((b) => b.callees.contains(root))) return const {};
    final plain = _PlainCode(bodies), makers = <Declaration, MirFunction>{};
    final made = <Declaration>{};
    for (final MapEntry(key: getter, value: variable) in _front.lazy.entries) {
      final body = bodies[getter];
      if (body == null || body.parameters.isNotEmpty) continue;
      final entry = body.blocks.first;
      if (entry.end case Branch(:final condition, :final yes, :final no)
          when _reads(entry, condition, variable.given)) {
        final maker = Declaration(
          library: getter.library,
          name: '${getter.name}.first',
        );
        final making = _whereUnbound(body, variable);
        if (!plain.makes(making, getter)) continue;
        makers[maker] = MirFunction(
          maker,
          making.blocks,
          signature: making.signature,
        );
        _code._signatures?[maker] = 0;
        // Whoever reads it finds a value.
        final given = ValueId(body.valueLimit);
        bodies[getter] = _pruneIntegerBranches(
          body.withBlocks([
            entry.changed(
              definitions: [...entry.definitions, (given, IntLiteral(1))],
              end: Branch(given, yes, no),
            ),
            ...body.blocks.skip(1),
          ]),
        );
        made.add(getter);
      }
    }
    if (made.isEmpty) return made;
    for (final start in starts) {
      bodies[start] = _callingFirst(makers.keys, bodies[start]!);
    }
    bodies.addAll(makers);
    makers.keys.forEach(_nameBody);
    return made;
  }

  static bool _reads(
    BasicBlock<MirOp> block,
    ValueId value,
    BindingWord word,
  ) => block.definitions.any(
    (d) => switch (d) {
      (final id, ReadBinding(word: final read)) => id == value && read == word,
      _ => false,
    },
  );

  /// What the thread of each new isolate runs.
  static Set<Declaration> _isolateStarts(
    Map<Declaration, MirFunction> bodies,
  ) => {
    for (final body in bodies.values)
      if (body.callees.contains(startIsolate))
        for (final b in body.blocks)
          for (final (_, op) in b.definitions)
            if (op case StaticCall(
              target: startIsolate,
              arguments: [_, final run, _],
            ))
              if (body.operations[run] case FunctionReference(:final target))
                target,
  };

  /// [body] with calls of all [functions] before anything else.
  static MirFunction _callingFirst(
    Iterable<Declaration> functions,
    MirFunction body,
  ) {
    var next = body.valueLimit;
    final entry = body.blocks.first;
    return body.withBlocks([
      entry.changed(
        definitions: [
          for (final id in functions)
            (ValueId(next++), StaticCall(id, const [])),
          ...entry.definitions,
        ],
      ),
      ...body.blocks.skip(1),
    ]);
  }
}

/// Tells of code whether it only makes new objects and computes, always
/// ends, and never fails.
final class _PlainCode(final Map<Declaration, MirFunction> _bodies) {
  final _known = <Declaration, int>{};

  /// How many operations can run before the program does for one variable, with
  /// those of the functions that it calls.
  static const _most = 64;

  /// Whether [making] does nothing else but give the variable of [getter] its
  /// value.
  bool makes(MirFunction making, Declaration getter) =>
      _operations(making, getter) <= _most;

  /// How many operations [body] has, with those of each call in it, or more than
  /// [_most] if these are too many or it is not plain.
  int _operations(MirFunction body, [Declaration? own]) {
    var operations = 0;
    final seen = <BlockId>{};
    for (final block in body.blocks) {
      seen.add(block.id);
      // Without a way back it comes to an end.
      if (block.end is! Return && block.end is! Jump && block.end is! Branch ||
          block.end.edges.any((e) => seen.contains(e.block))) {
        return _most + 1;
      }
      for (final (_, op) in block.definitions) {
        operations += _operationsOf(op, own);
        if (operations > _most) return operations;
      }
    }
    return operations;
  }

  int _operationsOf(MirOp op, Declaration? own) => switch (op) {
    StaticCall(:final target, :final signature) =>
      signature.returnsLanes ? _most + 1 : _ofFunction(target),
    WriteBinding(:final word) ||
    ReadBinding(:final word) => word.getter == own ? 1 : _most + 1,
    // All objects here are new, or constants that nothing changes.
    NewInstance() || WriteField() => 1,
    ReadField(:final weak) => weak ? _most + 1 : 1,
    _ => _isValue(op.effects) ? 1 : _most + 1,
  };

  static bool _isValue(Effects effects) =>
      !effects.calls &&
      !effects.collects &&
      effects.reads.isEmpty &&
      effects.writes.isEmpty;

  /// A function that leads back to itself is not plain.
  int _ofFunction(Declaration id) {
    if (_known[id] case final known?) return known;
    _known[id] = _most + 1;
    final body = _bodies[id];
    return _known[id] = body == null ? _most + 1 : 1 + _operations(body);
  }
}
