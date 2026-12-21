part of '../dartc_driver.dart';

// A pair can save at most the time spent on its shorter side. Allow 50 µs
// for create through join at up to five loop iterations per ns. See
// bench/parallel.md for the native crossover measurements.
const _launchNanos = 50 * 1000;
const _threadCost = _launchNanos * 5;
const _transferBytes = 2 * 1024 * 1024;

extension _NativeThreads on _Codegen {
  WorkerHost get _host => target.system == .linux ? .linux : .darwin;

  Map<Declaration, int> get _threadImports => threadImports(
    host: _host,
    adaptive: parallel.maximum != parallel.resident,
  );

  List<LirFunction> _threadRuntime(bool persistent) => threadServices(
    host: _host,
    symbol: _serviceSymbol,
    persistent: persistent,
    resident: parallel.resident,
    maximum: parallel.maximum,
    // A slow start stops further expansion for this batch.
    launchNanos: 5 * _launchNanos,
  );

  /// Analyze the exact bodies being emitted, including any loop formation.
  (Map<Declaration, MirFunction>, List<Fragment>) _parallelize(
    Map<Declaration, MirFunction> bodies,
    Iterable<Declaration> roots, {
    required bool transfers,
    required bool open,
    required bool persistent,
  }) {
    if (parallel.maximum == 0) return (bodies, const []);
    final work = scalarWork(
      bodies.values,
      scalars: _scalars,
      frameBytes: (body) {
        final code = body.lower();
        return integerFrameBound(code) + _numericFrameBound(code);
      },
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
    final runtime = _threadRuntime(persistent);
    if (open && entries.isNotEmpty) {
      _fitEntries(bodies, scheduled, entries, runtime);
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
    final helpers = _threadCode(entries, ranges, transfers, runtime, open);
    _verifyPrepared(scheduled.values);
    return (scheduled, helpers);
  }

  Set<String> _workerImports(bool transfers, bool persistent, bool open) => {
    if (!open || _host != .linux)
      for (final id in _threadImports.keys) _serviceSymbol(id),
    if (transfers && _host == .darwin) moveBytes.name,
    if (persistent && _host == .darwin) onProcessExit.name,
  };

  /// A public entry was admitted on the original call tree. Charge the
  /// same tree for its new frames, including the caller's dispatch path.
  /// Keep the original bodies below any entry outside the allowance.
  void _fitEntries(
    Map<Declaration, MirFunction> original,
    Map<Declaration, MirFunction> scheduled,
    Map<Declaration, LirFunction> entries,
    List<LirFunction> runtime,
  ) {
    // The indirect call enters one adapter. A sum range can add
    // a further six words to the original body.
    final extra = callFrameBounds(
      [
        ...runtime,
        if (_host == .linux)
          for (final build in linuxWorkerServices.values) build(),
      ],
      frameBytes: _host == .linux ? wordServiceFrameBound : integerFrameBound,
      indirectBytes:
          entries.values.map(integerFrameBound).reduce(max) +
          sumRangeValues * 8,
    )[runRanges]!;
    final bounded = _boundedEntries(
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
    bool open,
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
    final move = transfers ? transferFor(target) : null;
    final private = <String>{};
    String symbol(Declaration id) {
      if (id == moveBytes && move != null) return move.symbol;
      if (open && _host == .linux && _isService(id)) {
        return _privateService(id, private);
      }
      return symbols[id] ?? _serviceSymbol(id);
    }

    return [
      ?move,
      for (final fn in services)
        emitNativeFunction(target, fn, _serviceSymbol(fn.declaration), symbol),
      if (private.isNotEmpty)
        ..._linuxFunctions(target, private, isolated: true),
    ];
  }
}

/// Include process startup in the same assembly as the generated functions.
/// A mixed build can have megabytes of text and relocations in its prefix.
(String?, String?) _startup(
  Target target,
  String? entry,
  List<Fragment> functions, {
  required bool hosted,
}) {
  final dispatch = _serviceSymbol(runRanges);
  if (entry == null || !functions.any((f) => f.symbol == dispatch)) {
    return (null, null);
  }
  String append(LirFunction body) {
    final name = _serviceSymbol(body.declaration);
    functions.add(
      emitNativeFunction(
        target,
        body,
        name,
        (id) => id == threadBody ? entry : _serviceSymbol(id),
      ),
    );
    return name;
  }

  final linux = target.system == .linux;
  final main = threadEntry(_serviceSymbol, linux: linux, hosted: hosted);
  return (append(main), linux && hosted ? append(finishThreads()) : null);
}
