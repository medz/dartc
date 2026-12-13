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
    Iterable<Declaration> roots,
    bool transfers,
    bool checkBridgeStack,
  ) {
    final byId = {for (final body in bodies) body.declaration: body};
    final work = scalarWork(
      bodies,
      scalars: _scalars!,
      frameBytes: (body) => integerFrameBound(body.lower()),
    );
    final ranges = <Declaration, MirFunction>{
      // A range has five fresh words for the bounds, zero and loop parameters.
      for (final MapEntry(key: id, value: bounds) in work.entries)
        if (bounds.counter != null &&
            bounds.stackBytes + 48 <= _uncheckedStackBytes &&
            byId[id]!.valueLimit + 5 <= _maxMirValues)
          id: ?sumRange(byId[id]!, (
            library: 'dartc:sum',
            name: symbols[id]!,
          ), work: work),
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

    if (entries.isEmpty && !transfers) return (bodies, const []);
    final runtime = threadServices(
      linux: target.system == .linux,
      symbol: _serviceSymbol,
      persistent: entry != null,
      resident: parallel.resident,
      maximum: parallel.maximum,
      // A slow start stops further expansion for this batch.
      launchNanos: 5 * _launchNanos,
    );
    if (checkBridgeStack && entries.isNotEmpty) {
      _fitBridge(byId, scheduled, entries, runtime);
    }
    // An adapter for a range bypasses the original function. Keep that
    // function only if another caller or an external entry still needs it.
    if (entries.keys.any(ranges.containsKey)) {
      final live = _references(
        {
          for (final body in scheduled) body.declaration: body,
          for (final range in ranges.values) range.declaration: range,
        },
        [
          ...roots,
          for (final id in entries.keys) ranges[id]?.declaration ?? id,
        ],
      );
      scheduled.removeWhere((body) => !live.contains(body.declaration));
    }
    final helpers = _threadCode(entries, ranges, transfers, runtime);
    for (final body in scheduled) {
      _verifyMir(body, .functionOptimization, closed: true);
    }
    return (scheduled, helpers);
  }

  /// A mixed entry was admitted on the original call tree. Charge the
  /// same tree for its new frames, including the caller's dispatch path.
  /// Keep the original bodies below any entry outside the allowance.
  void _fitBridge(
    Map<Declaration, MirFunction> original,
    List<MirFunction> scheduled,
    Map<Declaration, LirFunction> entries,
    List<LirFunction> runtime,
  ) {
    // The indirect call enters one adapter. A sum range can add five
    // words to the original body, rounded up to a 16-byte boundary.
    final extra = callFrameBounds(
      runtime,
      indirectBytes: entries.values.map(integerFrameBound).reduce(max) + 48,
    )[runRanges]!;
    final plan = {for (final body in scheduled) body.declaration: body};
    final work = scalarWork(
      original.values,
      scalars: _scalars!,
      frameBytes: (before) {
        final after = plan[before.declaration]!;
        final frame = integerFrameBound(after.lower(symbol: _serviceSymbol));
        return identical(before, after) ? frame : frame + extra;
      },
    );
    final serial = _references(original, [
      for (final id in original.keys)
        if (work[id] == null || work[id]!.stackBytes > _uncheckedStackBytes) id,
    ]);
    if (serial.isEmpty) return;
    for (final (i, body) in scheduled.indexed) {
      if (serial.contains(body.declaration)) {
        scheduled[i] = original[body.declaration]!;
      }
    }
    final used = {for (final body in scheduled) ...body.callees};
    entries.removeWhere((_, f) => !used.contains(f.declaration));
  }

  List<Fragment> _threadCode(
    Map<Declaration, LirFunction> entries,
    Map<Declaration, MirFunction> ranges,
    bool transfers,
    List<LirFunction> runtime,
  ) {
    if (entries.isEmpty && !transfers) return const [];
    final reductions = [for (final id in entries.keys) ?ranges[id]];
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
  CompiledCode? bridge,
  required String entry,
  required String identifier,
  required bool namesFunctions,
}) {
  if (bridge case (:final fragments, :final imports)
      when fragments.isNotEmpty) {
    final (:wrapper, :storage) = _startup(target, entry, fragments);
    code = code.including(
      [...fragments, ?wrapper],
      imports: imports,
      zeroFill: storage,
    );
    entry = wrapper?.symbol ?? entry;
  }
  return linkNativeExecutable(
    code,
    target,
    entry: entry,
    identifier: identifier,
    namesFunctions: namesFunctions,
  );
}
