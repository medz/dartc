part of '../dartc_driver.dart';

// A pair can save at most the time spent on its shorter side. Allow 50 µs
// for create through join at up to five loop iterations per ns. See
// bench/parallel.md for the native crossover measurements.
const _launchNanos = 50 * 1000;
const _threadCost = _launchNanos * 5;
const _transferBytes = 2 * 1024 * 1024;

// A helper thread has a small stack. Only a task whose calls fit in this
// part of it moves there. Every other call stays with its caller.
const _taskStackBytes = 16 * 1024;

extension _NativeThreads on _Codegen {
  Host get _host => hostOf(target);

  /// Whether threads can share work, which only makes programs fast.
  bool get _shares => simplifies && threads != 1;

  List<LirFunction> _threadRuntime({
    required bool persistent,
    required bool hasIsolates,
  }) => threadServices(
    host: _host,
    symbol: _serviceSymbol,
    persistent: persistent,
    reservedBytes: hasIsolates ? 2 * _taskStackBytes : 0,
    maximum: threads == null ? null : threads! - 1,
    // A slow start stops further expansion for this batch.
    launchNanos: 5 * _launchNanos,
  );

  /// What a collection needs to share its work. Windows gives the heap no
  /// memory for as many places as the threads can need.
  MarkingThreads? _tracers({required bool hasIsolates}) =>
      _shares && _host != .windows
      ? MarkingThreads(
          _host,
          _serviceSymbol,
          most: threads,
          hasRivals: hasIsolates,
        )
      : null;

  /// Analyze the exact bodies being emitted, including any loop formation.
  /// It also gives the functions that a helper thread may run, and whether
  /// copies are among the work.
  (Map<Declaration, MirFunction>, List<Fragment>, Set<Declaration>, bool)
  _parallelize(
    Map<Declaration, MirFunction> bodies,
    Iterable<Declaration> roots, {
    required bool persistent,
    required bool hasIsolates,
  }) {
    if (!_shares) return (bodies, const [], const {}, false);
    final work = scalarWork(
      bodies.values,
      scalars: _scalars,
      frameBytes: (body) => integerFrameBound(
        body.settleLoops().lower(),
        isaOf(target).registers,
      ),
    );
    final ranges = <Declaration, SumRange>{
      for (final MapEntry(key: id, value: bounds) in work.entries)
        if (bounds.counter != null &&
            bounds.stackBytes + sumRangeValues * 8 <= _taskStackBytes &&
            bodies[id]!.valueLimit + sumRangeValues <= _maxInlined)
          id: ?sumRange(
            bodies[id]!,
            Declaration(library: 'dartc:sum', name: symbols[id]!),
            work: work,
          ),
    };
    final entries = <Declaration, LirFunction>{};
    Declaration worker(Declaration id) => entries.putIfAbsent(id, () {
      final entry = Declaration(library: 'dartc:worker', name: symbols[id]!);
      final range = ranges[id]?.body;
      return workerEntry(entry, range ?? bodies[id]!, reduction: range != null);
    }).declaration;

    final scheduled = ParallelCalls(
      run: runRanges,
      reductions: ranges,
      worker: worker,
      batch: (caller, index) => Declaration(
        library: 'dartc:batch',
        name: '${symbols[caller]}.$index',
      ),
      minimumIterations: _threadCost,
      stackBytes: _taskStackBytes,
      maxValues: _maxInlined,
    ).schedule(bodies, work);

    final onThreads = work.keys.toSet();
    final transfers =
        persistent && bodies.values.any((b) => _moves(b, entries.isNotEmpty));
    if (entries.isEmpty && !transfers) {
      return (bodies, const [], onThreads, false);
    }
    for (final MapEntry(key: id, value: body) in scheduled.entries) {
      _signatures?[id] = body.parameters.length;
    }
    final runtime = _threadRuntime(
      persistent: persistent,
      hasIsolates: hasIsolates,
    );
    if (entries.keys.any(ranges.containsKey)) {
      _dropBypassed(scheduled, ranges, [
        ...roots,
        for (final id in entries.keys) ranges[id]?.body.declaration ?? id,
      ]);
    }
    final helpers = _threadCode(entries, ranges, transfers, runtime);
    _verifyPrepared(scheduled.values);
    return (scheduled, helpers, onThreads, transfers);
  }

  /// An adapter for one of [ranges] bypasses the original function. Keeps that
  /// function only if another caller or an external entry still needs it.
  void _dropBypassed(
    Map<Declaration, MirFunction> bodies,
    Map<Declaration, SumRange> ranges,
    List<Declaration> roots,
  ) {
    final live = _references({
      ...bodies,
      for (final range in ranges.values) range.body.declaration: range.body,
    }, roots);
    bodies.removeWhere((id, _) => !live.contains(id));
  }

  /// Several threads share the trips of a loop over elements. One that only
  /// [moves] them is like a copy.
  LoopDivision? _division({required bool moves}) => !_shares
      ? null
      : LoopDivision(
          _transferBytes,
          _serviceSymbol,
          (part) =>
              integerFrameBound(part, isaOf(target).registers) <=
              _taskStackBytes,
          moves: moves,
        );

  /// The threads of a program that has only loops for them, with the
  /// [libraries]' names that they need.
  List<Fragment> _loopThreads(
    Set<String> libraries,
    bool persistent,
    bool hasIsolates,
  ) {
    libraries.addAll(_workerImports(false, persistent));
    final runtime = _threadRuntime(
      persistent: persistent,
      hasIsolates: hasIsolates,
    );
    return _threadCode(const {}, const {}, false, runtime);
  }

  Set<String> _workerImports(bool transfers, bool persistent) => {
    for (final id in threadImports(_host).keys) _serviceSymbol(id),
    if (transfers && _host != .linux) moveBytes.name,
    if (persistent && _host == .darwin) onProcessExit.name,
  };

  List<Fragment> _threadCode(
    Map<Declaration, LirFunction> entries,
    Map<Declaration, SumRange> ranges,
    bool transfers,
    List<LirFunction> runtime,
  ) {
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
      signatures.addAll(threadImports(_host));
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

/// Whether [body] copies enough for two threads. Almost every program copies a
/// number of bytes that only its run tells, and few of them copy much. So such
/// a copy brings no threads with it, but shares those that the program [has].
bool _moves(MirFunction body, bool has) {
  final ops = body.operations;
  return ops.values.any(
    (op) => switch (op) {
      CopySpan(:final count) => switch (ops[count]) {
        IntLiteral(:final value) => value >= 2 * _transferBytes,
        _ => has,
      },
      _ => false,
    },
  );
}

/// Adds the process startup of a command with workers and gives its symbol.
String? _startup(Target target, String? entry, List<Fragment> functions) {
  final dispatch = _serviceSymbol(runRanges);
  if (entry == null || !functions.any((f) => f.symbol == dispatch)) return null;
  final body = threadEntry(_serviceSymbol, host: hostOf(target));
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
