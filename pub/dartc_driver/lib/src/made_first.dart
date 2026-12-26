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
  final _known = <Declaration, bool>{};

  /// How many operations can run before the program does for one variable.
  static const _most = 64;

  /// Whether [making] does nothing else but give the variable of [getter] its
  /// value.
  bool makes(MirFunction making, Declaration getter) =>
      _isPlain(making, getter);

  bool _isPlain(MirFunction body, [Declaration? own]) {
    var operations = 0;
    final seen = <BlockId>{};
    for (final block in body.blocks) {
      seen.add(block.id);
      // Without a way back it comes to an end.
      if (block.end is! Return && block.end is! Jump && block.end is! Branch ||
          block.end.edges.any((e) => seen.contains(e.block))) {
        return false;
      }
      operations += block.definitions.length;
      if (operations > _most ||
          !block.definitions.every((d) => _isPlainStep(d.$2, own))) {
        return false;
      }
    }
    return true;
  }

  bool _isPlainStep(MirOp op, Declaration? own) => switch (op) {
    StaticCall(:final target, :final signature) =>
      !signature.returnsLanes && _isPlainFunction(target),
    WriteBinding(:final word) || ReadBinding(:final word) => word.getter == own,
    // All objects here are new, or constants that nothing changes.
    NewInstance() || WriteField() => true,
    ReadField(:final weak) => !weak,
    _ => _isValue(op.effects),
  };

  static bool _isValue(Effects effects) =>
      !effects.calls &&
      !effects.collects &&
      effects.reads.isEmpty &&
      effects.writes.isEmpty;

  /// A function that leads back to itself is not plain.
  bool _isPlainFunction(Declaration id) {
    if (_known[id] case final known?) return known;
    _known[id] = false;
    final body = _bodies[id];
    return _known[id] = body != null && _isPlain(body);
  }
}
