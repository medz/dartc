part of '../dartc_driver.dart';

/// Only scalar metadata and MIR survive into code generation. In particular
/// this state never holds an analyzer element or a source unit.
final class _Codegen(
  final Target target,
  final ({int resident, int? maximum}) parallel, {
  required final bool simplifies,
  required bool? verifiesSsa,
}) {
  final symbols = <Declaration, String>{};
  final imports = <Declaration, String>{};
  final _exits = <Declaration, int>{};
  final _literals = <String, String>{};
  Map<String, ConstantData> constants = const {};
  GeneralTags? general;
  final _scalars = <Declaration>{};
  late final Map<Declaration, int>? _signatures;

  this {
    // Every compilation with asserts on checks its SSA, as tests do.
    var asserts = false;
    assert(asserts = true);
    final verifies = verifiesSsa ?? asserts;
    _signatures = verifies
        ? {
            ...libraryServices,
            exportLock: 1,
            exportUnlock: 1,
            currentThread: 0,
            sameThread: 2,
            abortProcess: 0,
            decimalLine: 1,
            decimalText: 2,
            for (final e in HeapEntry.values) e.declaration: e.words,
          }
        : null;
  }

  void _verifyMir(
    MirFunction body,
    SsaPhase phase, {
    bool structured = false,
    bool closed = false,
  }) {
    if (_signatures case final signatures?) {
      verifyMir(
        body,
        phase,
        signatures,
        structured: structured,
        closed: closed,
      );
    }
  }

  void _verifyPrepared(Iterable<MirFunction> bodies) {
    for (final body in bodies) {
      _verifyMir(body, .functionOptimization, closed: true);
    }
  }

  String _literal(String s) =>
      _literals.putIfAbsent(s, () => 'dartc.string.${_literals.length}');

  Map<Declaration, int>? _entryArities(
    Map<Declaration, int>? base,
    Map<Declaration, CEntry> entries,
  ) => base == null || entries.isEmpty
      ? base
      : {
          ...base,
          for (final MapEntry(:key, :value) in entries.entries)
            if (value.prototype case final p?) key: p.arity,
        };

  Future<(CompiledCode, _Arguments, bool)> _compile(
    Iterable<Declaration> roots,
    Map<Declaration, MirFunction> prepared, {
    Map<BindingWord, int> bindings = const {},
    bool usesHeap = false,
    InitialGrant? grant,
    SsaCodeContract? contract,
    bool persistent = false,
    _Arguments mode = .unused,
    bool open = false,
    bool everyAllocation = false,
    bool transfers = false,
    Map<String, int> isolated = const {},
    bool hostLinked = false,
    Map<Declaration, CEntry> entries = const {},
    ({Declaration sender, Declaration body})? listener,
  }) async {
    if (listener != null) {
      _signatures?[compareExchangeWord] = 3;
      _signatures?.addAll(
        threadImports(linux: target.system == .linux, adaptive: false),
      );
    }
    final needsClassTags = !simplifies || prepared.values.any(_readsTags);
    final heapCalls = usesHeap
        ? _heapCalls(prepared, imports: imports.keys)
        : noHeapCalls;
    if (open) _verifyPrepared(prepared.values);
    final (scheduled, helpers) = _parallelize(
      prepared,
      roots.followedBy(contract?.requiredBodies ?? const []),
      transfers: transfers,
      open: open,
      persistent: persistent,
    );
    if (!identical(scheduled, prepared)) prepared.clear();
    final (functions, inputs, entry, arities) = _outputs(
      scheduled,
      roots,
      persistent ? heapCalls : noHeapCalls,
      command: persistent && !open,
      analyze: !open && !everyAllocation,
      batch: !usesHeap && helpers.isEmpty,
      mode: mode,
    );
    final legal = _entryArities(arities, entries);
    final libraries = <String>{
      if (helpers.isNotEmpty) ..._workerImports(transfers, persistent),
    };
    String symbol(Declaration id) {
      if (id.library == 'libc') libraries.add(id.name);
      return symbols[id] ?? imports[id] ?? _serviceSymbol(id);
    }

    Fragment emit(LirFunction lir) {
      if (legal != null) verifyLir(lir, legal);
      grant?.inspect(lir);
      return _compileFunction(
        target,
        lir,
        symbols[lir.declaration]!,
        symbol,
        isolated: isolated,
        hostLinked: hostLinked,
      );
    }

    LirFunction lower(MirFunction body) {
      if (body.declaration == listener?.sender) {
        return postMessage(sender: body.declaration);
      }
      final fn = body.lower(
        literal: _literal,
        symbol: symbol,
        bindings: bindings,
        needsClassTags: needsClassTags,
        argumentVector: mode == .vector,
        everyAllocation: everyAllocation,
        heapCalls: heapCalls,
        inputs: inputs,
        entry: entries[body.declaration],
      );
      return body.declaration == listener?.body ? deliverBatch(fn) : fn;
    }

    final fragments = <Fragment>[if (entry != null) emit(entry)];
    await _drain(functions).map(lower).map(emit).forEach(fragments.add);
    for (final MapEntry(key: exit, value: count) in _exits.entries) {
      final pair = nativeExit(exit, count);
      final arities = {for (final fn in pair) fn.declaration: count};
      for (final fn in pair) {
        if (legal != null) verifyLir(fn, arities);
        fragments.add(
          _compileService(
            target,
            fn,
            libraries,
            symbol,
            hostLinked: hostLinked,
          ),
        );
      }
    }
    return (
      (fragments: fragments..addAll(helpers), imports: libraries),
      entry == null ? mode : _Arguments.direct,
      inputs?.frameOnly ?? false,
    );
  }

  (
    Map<Declaration, MirFunction>,
    LoweringPlan?,
    LirFunction?,
    Map<Declaration, int>?,
  )
  _outputs(
    Map<Declaration, MirFunction> bodies,
    Iterable<Declaration> roots,
    HeapCalls closed, {
    required bool command,
    required bool analyze,
    required bool batch,
    required _Arguments mode,
  }) {
    if (!simplifies) return (bodies, null, null, _signatures);
    if (command) {
      bodies.addAll(decimalOutputs(bodies.values));
      if (analyze) {
        forwardVoidExits(
          bodies,
          returnsNull: const {consoleLine, decimalLine},
          terminates: commandError,
          exitsProcess: !batch && mode != .direct,
        );
      }
      if (_signatures != null) _verifyPrepared(bodies.values);
    }
    final inputs = analyze
        ? CallInputs(
            bodies,
            roots,
            closed: closed,
            frameBytes: command ? _uncheckedStackBytes : 0,
          )
        : null;
    final run = command && inputs != null && batch
        ? lineCommand(
            inputs,
            linux: target.system == .linux,
            vector: mode == .vector,
          )
        : null;
    final plan = inputs?.finish();
    final base = plan?.arities(_signatures) ?? _signatures;
    if (run == null) return (bodies, plan, null, base);
    bodies.clear();
    _verifyPrepared(run.producers.values);
    final arities = base == null ? null : {...base, ...run.arities};
    return (run.producers, plan, run.entry, arities);
  }

  /// Keep declaration order when inlining removes unreachable callees.
  void _prepare(
    Iterable<Declaration> roots,
    Map<Declaration, MirFunction> bodies, {
    bool closed = true,
  }) {
    final pending = roots.toList();
    final leaves = simplifies ? LeafInliner(bodies) : null;
    final reached = <Declaration, MirFunction>{};
    while (pending.isNotEmpty) {
      final declaration = pending.removeLast();
      if (reached.containsKey(declaration)) continue;
      final body = bodies[declaration]!;
      final next = leaves?.inline(body, maxValues: _maxMirValues) ?? body;
      if (!identical(next, body)) {
        _verifyMir(next, .libraryOptimization, closed: closed);
      }
      final optimized = simplifies
          ? next.optimize(addShift: target.architecture == .arm64 ? 63 : 3)
          : next;
      if (!identical(next, optimized)) {
        _verifyMir(optimized, .functionOptimization, closed: closed);
      }
      reached[declaration] = optimized;
      pending.addAll(next.callees.where(bodies.containsKey));
    }
    bodies.removeWhere((id, _) => !reached.containsKey(id));
    bodies.addAll(reached);
    if (!closed || !simplifies) return;
    final folded = LeafInliner(bodies)
        .inlineDifferences(maxValues: _maxMirValues);
    if (folded.isEmpty) return;
    _verifyPrepared(folded.values);
    bodies.addAll(folded);
    final live = _references(bodies, roots);
    bodies.removeWhere((id, _) => !live.contains(id));
  }
}

/// Cross-function analysis is complete. Keep the emission order, releasing
/// each body before the next one enters lowering.
Stream<MirFunction> _drain(Map<Declaration, MirFunction> bodies) async* {
  for (final id in bodies.keys.toList(growable: false)) {
    yield bodies.remove(id)!;
  }
}

Fragment _compileFunction(
  Target target,
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
  bool hostLinked = false,
}) => switch (target.architecture) {
  .x64 => x64.compileFunction(function, symbol, symbolOf, isolated: isolated),
  .arm64 => compileFunction(
    function,
    symbol,
    symbolOf,
    isolated: isolated,
    lse: target == .macosArm64,
    // Only dartc's Mach-O layout starts the heap state on a page. A host
    // linker places it anywhere, so each access names its low bits.
    pageStarts: target == .macosArm64 && !hostLinked
        ? const {heapState}
        : const {},
  ),
};

/// Inlining can leave the caller as the only reachable user of a tag.
bool _readsTags(MirFunction body) => body.blocks.any(
  (b) => b.definitions.any(
    (d) => d.$2 is ClassTag || d.$2 is ValueTag || d.$2 is JoinStrings,
  ),
);
