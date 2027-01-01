part of '../dartc_frontend.dart';

extension on LibraryMir {
  /// A program that records no traces has no use for lines.
  void _dropLines(List<BuiltFunction> bodies) {
    for (final body in bodies) {
      body.code.dropLines();
    }
  }

  /// What later phases ask besides [functions]. [exports] have to be among
  /// them, and so does the [start].
  ProgramFacts _facts(
    Iterable<BuiltFunction> functions,
    Set<ExecutableElement> exports,
  ) {
    final built = {for (final f in functions) f.code.declaration};
    final heapless = _heaplessAmong(built);
    return ProgramFacts(
      start: start,
      eventLoop: eventLoop,
      libraryCleanup: libraryCleanup,
      entries: entries,
      heapless: heapless,
      places: {
        if (heapless.isNotEmpty)
          for (final MapEntry(:key, :value) in declarations.entries)
            key: (
              name: _label(value),
              at: positionAt(value.source.file, value.offset),
            ),
      },
      constants: constants,
      failures: _failures.made,
      layouts: layouts,
      generalTags: _general,
      labels: _readsNames
          ? (
              base: _namesBase,
              names: {
                for (final MapEntry(:key, :value) in declarations.entries)
                  key: _frame(value),
              },
            )
          : null,
      features: _features?.facts,
      scalarFunctions: _scalarFunctions,
      readsTraces: readsTraces,
      tracesErrors: tracesErrors,
      startsIsolates: startsIsolates,
      servesHandles: servesHandles,
      initial: {
        for (final MapEntry(:key, :value) in variables.entries)
          key: ?value.initial,
      },
      lazy: {
        for (final MapEntry(:key, :value) in variables.entries)
          if (value.initial == null)
            key: (
              given: value.given,
              single: value.single,
              isFinal: value.isFinal,
            ),
      },
      refusals: {
        for (final id in {?start, for (final f in functions) ...f.callees})
          if (!built.contains(id)) id: _unbuilt(id),
        for (final e in exports)
          if (declarationOf(e) case final id when !built.contains(id))
            id: _unbuilt(id, e),
      },
    );
  }

  /// Where and why [declaration] has no body: where building it stopped, or
  /// else its first use. Without one it is the name of [element], and that of
  /// the entry point if no source declares it.
  Refusal _unbuilt(Declaration declaration, [ExecutableElement? element]) {
    if (_refusals[declaration] case final site?) {
      return Refusal(unsupportedReason(site), _positionOf(site));
    }
    final target = element ?? declarations[declaration];
    final reason = target == null
        ? 'an operation on values of several types'
        : unsupportedUse(target);
    if (uses[declaration] case final use?) {
      return Refusal(reason, _positionOf(use));
    }
    final named = target ?? entry;
    return Refusal(
      reason,
      named == null ? null : positionAt(named.source.file, named.offset),
    );
  }

  Position _positionOf(Site site) => positionAt(site.source.file, site.offset);
}
