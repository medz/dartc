part of '../dartc_driver.dart';

// A pair can save at most the time spent on its shorter side. Allow 50 µs
// for create through join at up to five loop iterations per ns. See
// bench/parallel.dart for the native crossover measurements.
const _launchNanos = 50 * 1000;
const _threadCost = _launchNanos * 5;
const _transferBytes = 2 * 1024 * 1024;

extension _NativeThreads on _Codegen {
  Map<Declaration, int> get _threadImports => threadImports(
    linux: target.system == .linux,
    adaptive: parallel.maximum != parallel.resident,
  );

  /// Analyze the exact bodies being emitted, including any loop formation.
  (Map<Declaration, MirFunction>, List<Fragment>) _parallelize(
    Map<Declaration, MirFunction> bodies,
    Iterable<Declaration> roots, {
    required bool transfers,
    required bool checkBridgeStack,
    required bool persistent,
  }) {
    if (parallel.maximum == 0) return (bodies, const []);
    final work = scalarWork(
      bodies.values,
      scalars: _scalars,
      frameBytes: (body) => integerFrameBound(body.lower()),
    );
    final ranges = <Declaration, SumRange>{
      for (final MapEntry(key: id, value: bounds) in work.entries)
        if (bounds.counter != null &&
            bounds.stackBytes + sumRangeValues * 8 <= _uncheckedStackBytes &&
            bodies[id]!.valueLimit + sumRangeValues <= _maxMirValues)
          id: ?sumRange(bodies[id]!, (
            library: 'dartc:sum',
            name: symbols[id]!,
          ), work: work),
    };
    final entries = <Declaration, LirFunction>{};
    Declaration worker(Declaration id) => entries.putIfAbsent(id, () {
      final entry = (library: 'dartc:worker', name: symbols[id]!);
      final range = ranges[id]?.body;
      return workerEntry(entry, range ?? bodies[id]!, reduction: range != null);
    }).declaration;

    final scheduled = ParallelCalls(
      run: runRanges,
      reductions: ranges,
      worker: worker,
      minimumIterations: _threadCost,
      stackBytes: _uncheckedStackBytes,
      maxValues: _maxMirValues,
    ).schedule(bodies, work);

    if (entries.isEmpty && !transfers) return (bodies, const []);
    final runtime = threadServices(
      linux: target.system == .linux,
      symbol: _serviceSymbol,
      persistent: persistent,
      resident: parallel.resident,
      maximum: parallel.maximum,
      // A slow start stops further expansion for this batch.
      launchNanos: 5 * _launchNanos,
    );
    if (checkBridgeStack && entries.isNotEmpty) {
      _fitBridge(bodies, scheduled, entries, runtime);
    }
    // An adapter for a range bypasses the original function. Keep that
    // function only if another caller or an external entry still needs it.
    if (entries.keys.any(ranges.containsKey)) {
      final live = _references(
        {
          ...scheduled,
          for (final range in ranges.values) range.body.declaration: range.body,
        },
        [
          ...roots,
          for (final id in entries.keys) ranges[id]?.body.declaration ?? id,
        ],
      );
      scheduled.removeWhere((id, _) => !live.contains(id));
    }
    final helpers = _threadCode(entries, ranges, transfers, runtime);
    _verifyPrepared(scheduled.values);
    return (scheduled, helpers);
  }

  Set<String> _workerImports(bool transfers, bool persistent) => {
    for (final id in _threadImports.keys) id.name,
    if (transfers) moveBytes.name,
    if (persistent) onProcessExit.name,
  };

  /// A mixed entry was admitted on the original call tree. Charge the
  /// same tree for its new frames, including the caller's dispatch path.
  /// Keep the original bodies below any entry outside the allowance.
  void _fitBridge(
    Map<Declaration, MirFunction> original,
    Map<Declaration, MirFunction> scheduled,
    Map<Declaration, LirFunction> entries,
    List<LirFunction> runtime,
  ) {
    // The indirect call enters one adapter. A sum range can add
    // a further six words to the original body.
    final extra = callFrameBounds(
      runtime,
      indirectBytes:
          entries.values.map(integerFrameBound).reduce(max) +
          sumRangeValues * 8,
    )[runRanges]!;
    final bounded = _boundedBridge(
      original,
      _scalars,
      imports.keys,
      plan: scheduled,
      dispatch: extra,
    );
    final serial = _references(original, [
      for (final id in original.keys)
        if (!bounded.contains(id)) id,
    ]);
    if (serial.isEmpty) return;
    scheduled.updateAll(
      (id, body) => serial.contains(id) ? original[id]! : body,
    );
    final used = {for (final body in scheduled.values) ...body.callees};
    entries.removeWhere((_, f) => !used.contains(f.declaration));
  }

  List<Fragment> _threadCode(
    Map<Declaration, LirFunction> entries,
    Map<Declaration, SumRange> ranges,
    bool transfers,
    List<LirFunction> runtime,
  ) {
    if (entries.isEmpty && !transfers) return const [];
    final reductions = [for (final id in entries.keys) ?ranges[id]?.body];
    for (final fn in reductions) {
      _signatures?[fn.declaration] = fn.parameters.length;
      _verifyMir(fn, .functionOptimization, closed: true);
    }
    final services = [
      if (transfers) ...transferServices(_serviceSymbol, _transferBytes),
      for (final fn in reductions) fn.lower(),
      ...entries.values,
      ...runtime,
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

/// Include process startup in the same assembly as the generated functions.
/// A mixed build can have megabytes of text and relocations in its prefix.
({Fragment? wrapper, Map<String, int> storage}) _startup(
  Target target,
  String entry,
  List<Fragment> functions,
) {
  final dispatch = _serviceSymbol(runRanges);
  if (!functions.any((f) => f.symbol == dispatch)) {
    return (wrapper: null, storage: const {});
  }
  final wrapper = _compileFunction(
    target,
    threadEntry(_serviceSymbol),
    _serviceSymbol(threadMain),
    (id) => id == threadBody ? entry : _serviceSymbol(id),
  );
  return (wrapper: wrapper, storage: {threadPool: threadPoolBytes});
}

/// Add the selected SSA bodies to an executable owned by a mixed caller.
Uint8List linkExecutable(
  NativeObject code,
  Target target, {
  required String entry,
  required String identifier,
  required bool namesFunctions,
}) {
  if (code.text.symbols.containsKey(_serviceSymbol(runRanges))) {
    final wrapper = _compileFunction(
      target,
      threadEntry(_serviceSymbol),
      _serviceSymbol(threadMain),
      (id) => id == threadBody ? entry : _serviceSymbol(id),
    );
    code = code.including([wrapper], zeroFill: {threadPool: threadPoolBytes});
    entry = wrapper.symbol;
  }
  return linkNativeExecutable(
    code,
    target,
    entry: entry,
    identifier: identifier,
    namesFunctions: namesFunctions,
  );
}
