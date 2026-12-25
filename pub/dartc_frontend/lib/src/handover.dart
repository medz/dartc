part of '../dartc_frontend.dart';

extension on LibraryMir {
  /// What later phases ask besides [functions]. [exports] have to be among
  /// them, and so does the [start].
  ProgramFacts _facts(
    Iterable<MirFunction> functions,
    Set<ExecutableElement> exports,
  ) {
    final built = {for (final f in functions) f.declaration};
    return ProgramFacts(
      start: start,
      eventLoop: eventLoop,
      entries: entries,
      constants: constants,
      failures: _failures.made,
      layouts: layouts,
      generalTags: _general,
      labels: _readsNames
          ? (
              base: _namesBase,
              names: {
                for (final MapEntry(:key, :value) in declarations.entries)
                  key: _label(value),
              },
            )
          : null,
      features: _features?.facts,
      scalarFunctions: _scalarFunctions,
      readsTraces: readsTraces,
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
    if (_refusals[declaration] case final node?) {
      return Refusal(
        '${unsupportedReason(node)}: ${_excerpt(node)}',
        positionOf(node),
      );
    }
    final target = element ?? declarations[declaration];
    final reason = target == null
        ? 'an operation on values of any type'
        : unsupportedUse(target);
    if (uses[declaration] case final use?) {
      return Refusal('$reason: ${_excerpt(use)}', positionOf(use));
    }
    final named = target ?? entry;
    return Refusal(reason, named == null ? null : placeOf(named));
  }
}

String _excerpt(AstNode node) {
  final text = node.toSource().split('\n').first;
  return '`${text.length > 60 ? '${text.substring(0, 60)}…' : text}`';
}

/// Where [node] starts.
({String path, int line, int column}) positionOf(AstNode node) {
  final unit = node.root as CompilationUnit;
  final at = unit.lineInfo.getLocation(node.offset);
  return (
    path: unit.declaredFragment!.source.fullName,
    line: at.lineNumber,
    column: at.columnNumber,
  );
}
