part of '../dartc_driver.dart';

// A pair can save at most the time spent on its shorter side. Allow 50 µs
// for create through join at up to five loop iterations per ns. See
// bench/parallel.dart for the native crossover measurements.
const _threadCost = 50 * 1000 * 5;

/// A mixed caller chooses its entries before MIR simplification. A counted
/// tail call must therefore fit the bridge in both modes.
Iterable<Declaration> _boundedScalars(
  Map<Declaration, MirFunction> bodies,
  Set<Declaration> scalars,
) {
  Set<Declaration> bounded(Iterable<MirFunction> functions) {
    final work = scalarWork(
      functions,
      scalars: scalars,
      frameBytes: (body) => integerFrameBound(body.lower()),
    );
    return {
      for (final MapEntry(:key, :value) in work.entries)
        if (value.stackBytes <= _uncheckedStackBytes) key,
    };
  }

  final plain = bounded(bodies.values);
  final inliner = LeafInliner(bodies);
  return plain.intersection(
    bounded([
      for (final id in plain)
        inliner.inline(bodies[id]!, maxValues: _maxMirValues).optimize(),
    ]),
  );
}

extension _NativeThreads on ObjectPlan {
  /// Analyze the exact bodies being emitted, including any loop formation.
  /// Only the resulting MIR crosses into the compiler isolates.
  (List<MirFunction>, List<Fragment>) _parallelize(
    List<MirFunction> functions,
    bool simplifies,
  ) {
    final bodies = [
      for (final body in functions) simplifies ? body.optimize() : body,
    ];
    final byId = {for (final body in bodies) body.declaration: body};
    final work = scalarWork(
      bodies,
      scalars: _scalars!,
      frameBytes: (body) => integerFrameBound(body.lower()),
    );
    final entries = <Declaration, LirFunction>{};
    Declaration worker(Declaration id) => entries.putIfAbsent(id, () {
      final entry = (library: 'dartc:worker', name: symbols[id]!);
      return workerEntry(entry, byId[id]!);
    }).declaration;

    final scheduled = ParallelCalls(
      start: startWorker,
      finish: finishWorker,
      worker: worker,
      minimumIterations: _threadCost,
      stackBytes: _uncheckedStackBytes,
      maxValues: _maxMirValues,
    ).schedule(bodies, work);

    final helpers = <Fragment>[];
    if (entries.isNotEmpty) {
      final services = [launchWorker(), awaitWorker(), ...entries.values];
      final signatures = _signatures;
      if (signatures != null) {
        signatures.addAll(threadImports);
        for (final fn in services) {
          signatures[fn.declaration] = fn.parameters.length;
          verifyLir(fn, signatures);
        }
      }
      for (final fn in services) {
        helpers.add(
          _compileFunction(
            target,
            fn,
            _serviceSymbol(fn.declaration),
            (id) => symbols[id] ?? _serviceSymbol(id),
          ),
        );
      }
    }
    for (final body in scheduled) {
      _verifyMir(body, .functionOptimization, closed: true);
    }
    return (scheduled, helpers);
  }
}
