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
            _waitToPublish: 1,
            ...threadImports(host: _host, adaptive: false),
            nextTicket: 1,
            suspendNative: 1,
            resumeNative: 1,
            currentThread: 0,
            if (target.system == .linux) ...linuxCallbackCalls,
            sameThread: 2,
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
    _ExportPlan? exports,
  ) => base == null || exports == null || exports.entered.isEmpty
      ? base
      : {
          ...base,
          for (final MapEntry(:key, :value) in exports.entered.entries)
            if (value.prototype case final p?) key: p.arity,
        };

  String Function(Declaration) _resolver(
    Set<String> libraries,
    _ExportPlan? exports,
  ) => (id) {
    if (_isService(id)) {
      final name = exports?.service(id) ?? _serviceSymbol(id);
      libraries.add(name);
      return name;
    }
    return symbols[id] ?? imports[id] ?? _serviceSymbol(id);
  };

  Fragment Function(LirFunction) _emitter(
    Map<Declaration, int>? legal,
    InitialGrant? grant,
    String Function(Declaration) symbol,
    Map<String, int> isolated,
    bool hostLinked,
    bool frameRoots,
  ) => (lir) {
    if (legal != null) verifyLir(lir, legal);
    grant?.inspect(lir);
    final fragment = _compileFunction(
      target,
      lir,
      symbol(lir.declaration),
      symbol,
      isolated: isolated,
      hostLinked: hostLinked,
      frameRoots: frameRoots,
    );
    assert(
      !frameRoots || fragment.safepoints.every((p) => p.registers.isEmpty),
    );
    return fragment;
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
    _ExportPlan? exports,
    _Callbacks? callbacks,
  }) async {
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
    final legal = _entryArities(arities, exports);
    final libraries = helpers.isEmpty
        ? <String>{}
        : _workerImports(transfers, persistent, open);
    final symbol = _resolver(libraries, exports);

    // A native caller can interrupt the register chain at any depth. Use
    // the same slot convention throughout a reentrant image.
    final suspends = heapCalls.collecting.contains(suspendNative);
    final emit = _emitter(legal, grant, symbol, isolated, hostLinked, suspends);

    LirFunction lower(MirFunction body) {
      final lir =
          callbacks?.sender(body.declaration) ??
          body.lower(
            literal: _literal,
            symbol: symbol,
            callbackThread: callbacks?.thread ?? .darwin,
            bindings: bindings,
            needsClassTags: needsClassTags,
            argumentVector: mode == .vector,
            everyAllocation: everyAllocation,
            heapCalls: heapCalls,
            inputs: inputs,
            entry: exports?.entered[body.declaration],
          );
      return exports?.order(lir) ?? lir;
    }

    final fragments = <Fragment>[if (entry != null) emit(entry)];
    await _drain(functions).map(lower).map(emit).forEach(fragments.add);
    if (suspends) fragments.add(emit(nativeExit()));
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
    Set<Declaration> returningEntries = const {},
  }) {
    final pending = roots.toList();
    final leaves = simplifies
        ? LeafInliner(bodies, returningEntries: returningEntries)
        : null;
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
  bool frameRoots = false,
}) => switch (target.architecture) {
  .x64 => x64.compileFunction(
    function,
    symbol,
    symbolOf,
    isolated: isolated,
    frameRoots: frameRoots,
  ),
  .arm64 => compileFunction(
    function,
    symbol,
    symbolOf,
    isolated: isolated,
    frameRoots: frameRoots,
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
