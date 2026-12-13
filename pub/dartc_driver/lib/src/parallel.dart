part of '../dartc_driver.dart';

// A pair can save at most the time spent on its shorter side. Allow 50 µs
// for create through join at up to five loop iterations per ns. See
// bench/parallel.dart for the native crossover measurements.
const _launchNanos = 50 * 1000;
const _threadCost = _launchNanos * 5;
const _transferBytes = 2 * 1024 * 1024;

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
  Map<Declaration, int> get _threadImports => threadImports(
    linux: target.system == .linux,
    adaptive: parallel.maximum != parallel.resident,
  );

  /// Analyze the exact bodies being emitted, including any loop formation.
  (List<MirFunction>, List<Fragment>) _parallelize(
    List<MirFunction> bodies,
    bool transfers,
  ) {
    final byId = {for (final body in bodies) body.declaration: body};
    final work = scalarWork(
      bodies,
      scalars: _scalars!,
      frameBytes: (body) => integerFrameBound(body.lower()),
    );
    final ranges = <Declaration, MirFunction>{
      for (final id in work.keys)
        if (work[id]!.counter == 0 && byId[id]!.valueLimit < _maxMirValues)
          id: ?sumRange(byId[id]!, (library: 'dartc:sum', name: symbols[id]!)),
    };
    final entries = <Declaration, LirFunction>{};
    Declaration worker(Declaration id) => entries.putIfAbsent(id, () {
      final entry = (library: 'dartc:worker', name: symbols[id]!);
      final range = ranges[id];
      return workerEntry(entry, range ?? byId[id]!, reduction: range != null);
    }).declaration;

    final scheduled = ParallelCalls(
      run: runRanges,
      reductions: ranges.keys.toSet(),
      worker: worker,
      minimumIterations: _threadCost,
      stackBytes: _uncheckedStackBytes,
      maxValues: _maxMirValues,
    ).schedule(bodies, work);

    final helpers = _threadCode(entries, ranges, transfers);
    for (final body in scheduled) {
      _verifyMir(body, .functionOptimization, closed: true);
    }
    return (scheduled, helpers);
  }

  List<Fragment> _threadCode(
    Map<Declaration, LirFunction> entries,
    Map<Declaration, MirFunction> ranges,
    bool transfers,
  ) {
    if (entries.isEmpty && !transfers) return const [];
    final reductions = [for (final id in entries.keys) ?ranges[id]];
    for (final fn in reductions) {
      _signatures?[fn.declaration] = fn.parameters.length;
      _verifyMir(fn, .functionOptimization, closed: true);
    }
    final services = [
      ...threadServices(
        linux: target.system == .linux,
        symbol: _serviceSymbol,
        persistent: entry != null,
        resident: parallel.resident,
        maximum: parallel.maximum,
        // A slow start stops further expansion for this batch.
        launchNanos: 5 * _launchNanos,
      ),
      if (transfers) ...transferServices(_serviceSymbol, _transferBytes),
      for (final fn in reductions) fn.lower(),
      ...entries.values,
    ];
    if (_signatures case final signatures?) {
      signatures.addAll(_threadImports);
      if (transfers) signatures[moveBytes] = 3;
      for (final fn in services) {
        signatures[fn.declaration] = fn.parameters.length;
      }
      for (final fn in services) {
        verifyLir(fn, signatures);
      }
    }
    return [
      for (final fn in services)
        _compileFunction(
          target,
          fn,
          _serviceSymbol(fn.declaration),
          (id) => symbols[id] ?? _serviceSymbol(id),
        ),
    ];
  }
}

/// Both kinds of executable own their pool until the program returns.
Uint8List linkExecutable(
  NativeObject code,
  Target target, {
  required String entry,
  required String identifier,
  required bool namesFunctions,
}) {
  var start = entry;
  if (code.text.symbols.containsKey(_serviceSymbol(runRanges))) {
    start = _serviceSymbol(threadMain);
    final wrapper = _compileFunction(
      target,
      threadEntry(_serviceSymbol),
      start,
      (id) => id == threadBody ? entry : _serviceSymbol(id),
    );
    code = code.including(
      [wrapper],
      imports: [onProcessExit.name],
      zeroFill: {threadPool: threadPoolBytes},
    );
  }
  return linkNativeExecutable(
    code,
    target,
    entry: start,
    identifier: identifier,
    namesFunctions: namesFunctions,
  );
}
