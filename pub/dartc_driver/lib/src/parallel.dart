part of '../dartc_driver.dart';

// A pair can save at most the time spent on its shorter side. Allow 50 µs
// for create through join at up to five loop iterations per ns. See
// bench/parallel.md for the native crossover measurements.
const _launchNanos = 50 * 1000;
const _threadCost = _launchNanos * 5;
const _transferBytes = 2 * 1024 * 1024;

// A helper thread has a small stack. Only a task whose calls fit in this
// part of it moves there. Every other call stays with its caller.
const _taskStackBytes = 4096;

final _numericFrames = <Declaration, int>{};

/// The frames of [code] and of the numeric services it calls.
int _taskFrames(LirFunction code) {
  var peak = 0;
  for (final block in code.blocks) {
    for (final (_, op) in block.definitions) {
      if (op case CallDirect(:final target)
          when numericServices.containsKey(target)) {
        peak = max(
          peak,
          _numericFrames[target] ??= _taskFrames(
            numericServices[target]!.build(),
          ),
        );
      }
    }
  }
  return integerFrameBound(code) + peak;
}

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
    required bool persistent,
  }) {
    if (parallel.maximum == 0) return (bodies, const []);
    final work = scalarWork(
      bodies.values,
      scalars: _scalars,
      frameBytes: (body) => _taskFrames(body.settleLoops().lower()),
    );
    final ranges = <Declaration, SumRange>{
      for (final MapEntry(key: id, value: bounds) in work.entries)
        if (bounds.counter != null &&
            bounds.stackBytes + sumRangeValues * 8 <= _taskStackBytes &&
            bodies[id]!.valueLimit + sumRangeValues <= _maxInlined)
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
      stackBytes: _taskStackBytes,
      maxValues: _maxInlined,
    ).schedule(bodies, work);

    if (entries.isEmpty && !transfers) return (bodies, const []);
    final runtime = _threadRuntime(persistent);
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
    for (final id in _threadImports.keys) _serviceSymbol(id),
    if (transfers && _host == .darwin) moveBytes.name,
    if (persistent && _host == .darwin) onProcessExit.name,
  };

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
      for (final fn in reductions) fn.settleLoops().lower(),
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
    String symbol(Declaration id) => id == moveBytes && move != null
        ? move.symbol
        : symbols[id] ?? _serviceSymbol(id);

    return [
      ?move,
      for (final fn in services)
        emitNativeFunction(target, fn, _serviceSymbol(fn.declaration), symbol),
    ];
  }
}

/// Adds the process startup of a command with workers and gives its symbol.
String? _startup(Target target, String? entry, List<Fragment> functions) {
  final dispatch = _serviceSymbol(runRanges);
  if (entry == null || !functions.any((f) => f.symbol == dispatch)) return null;
  final body = threadEntry(_serviceSymbol, linux: target.system == .linux);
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
