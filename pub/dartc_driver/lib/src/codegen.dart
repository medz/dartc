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
  final _scalars = <Declaration>{};
  late final Map<Declaration, int>? _signatures;

  this {
    // Every compilation with asserts on checks its SSA, as tests do.
    var asserts = false;
    assert(asserts = true);
    final verifies = verifiesSsa ?? asserts;
    _signatures = verifies
        ? Map.of(const {
            ...libraryServices,
            decimalLine: 1,
            decimalText: 2,
            allocateObject: 2,
            allocateBytes: 2,
            rememberStore: 1,
          })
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

  (CompiledCode, _Arguments, bool) _compile(
    Iterable<Declaration> roots,
    Map<Declaration, MirFunction> bodies, {
    Map<BindingWord, int> bindings = const {},
    Map<Declaration, MirOp> constantResults = const {},
    bool usesHeap = false,
    InitialGrant? grant,
    SsaCodeContract? contract,
    bool persistent = false,
    _Arguments mode = .unused,
    bool checkBridgeStack = false,
    bool everyAllocation = false,
    bool transfers = false,
    Map<String, int> isolated = const {},
  }) {
    final prepared = checkBridgeStack
        ? bodies
        : _prepare(roots, bodies, constantResults);
    final needsClassTags = !simplifies || prepared.values.any(_readsTags);
    final heapCalls = usesHeap
        ? _heapCalls(
            prepared,
            imports: checkBridgeStack ? imports.keys : const [],
          )
        : noHeapCalls;
    if (checkBridgeStack) _verifyPrepared(prepared.values);
    final (scheduled, helpers) = _parallelize(
      prepared,
      roots.followedBy(contract?.requiredBodies ?? const []),
      transfers: transfers,
      checkBridgeStack: checkBridgeStack,
      persistent: persistent,
    );
    final (functions, inputs, entry, arities) = _outputs(
      scheduled,
      roots,
      persistent ? heapCalls : noHeapCalls,
      command: persistent && !checkBridgeStack,
      analyze: !checkBridgeStack && !everyAllocation,
      batch: !usesHeap && helpers.isEmpty,
      mode: mode,
    );
    final libraries = helpers.isEmpty
        ? <String>{}
        : _workerImports(transfers, persistent);
    String symbol(Declaration id) {
      if (id.library == 'libc') libraries.add(id.name);
      return symbols[id] ?? imports[id] ?? _serviceSymbol(id);
    }

    Fragment emit(LirFunction lir) {
      if (arities != null) verifyLir(lir, arities);
      grant?.inspect(lir);
      final name = symbols[lir.declaration]!;
      return _compileFunction(target, lir, name, symbol, isolated: isolated);
    }

    final code = (
      fragments: [
        if (entry != null) emit(entry),
        for (final body in functions)
          emit(
            body.lower(
              literal: (s) => _literals[s]!,
              symbol: symbol,
              bindings: bindings,
              needsClassTags: needsClassTags,
              argumentVector: mode == .vector,
              everyAllocation: everyAllocation,
              heapCalls: heapCalls,
              inputs: inputs,
            ),
          ),
        ...helpers,
      ],
      imports: libraries,
    );
    return (code, entry == null ? mode : .direct, inputs?.frameOnly ?? false);
  }

  (Iterable<MirFunction>, CallInputs?, LirFunction?, Map<Declaration, int>?)
  _outputs(
    Map<Declaration, MirFunction> bodies,
    Iterable<Declaration> roots,
    HeapCalls closed, {
    required bool command,
    required bool analyze,
    required bool batch,
    required _Arguments mode,
  }) {
    if (!simplifies) return (bodies.values, null, null, _signatures);
    if (command) {
      final render = decimalOutputs(bodies.values);
      if (render.isNotEmpty) bodies = {...bodies, ...render};
      if (analyze) {
        bodies = forwardVoidExits(
          bodies.values,
          returnsNull: const {consoleLine, decimalLine},
          terminates: commandError,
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
    final base = inputs?.arities(_signatures) ?? _signatures;
    final run = command && inputs != null && batch
        ? lineCommand(
            inputs,
            linux: target.system == .linux,
            vector: mode == .vector,
          )
        : null;
    if (run == null) return (bodies.values, inputs, null, base);
    _verifyPrepared(run.producers.values);
    final arities = base == null ? null : {...base, ...run.arities};
    return (run.producers.values, inputs, run.entry, arities);
  }

  /// Keep declaration order when inlining removes unreachable callees.
  Map<Declaration, MirFunction> _prepare(
    Iterable<Declaration> roots,
    Map<Declaration, MirFunction> bodies,
    Map<Declaration, MirOp> constantResults, {
    bool closed = true,
  }) {
    final pending = roots.toList();
    final leaves = simplifies ? LeafInliner(bodies) : null;
    final reached = <Declaration, MirFunction>{};
    while (pending.isNotEmpty) {
      final declaration = pending.removeLast();
      if (reached.containsKey(declaration)) continue;
      final body = bodies[declaration]!;
      final next = (leaves?.inline(body, maxValues: _maxMirValues) ?? body)
          .foldCalls(constantResults);
      if (!identical(next, body)) {
        _verifyMir(next, .libraryOptimization, closed: closed);
      }
      final optimized = simplifies ? next.optimize() : next;
      if (!identical(next, optimized)) {
        _verifyMir(optimized, .functionOptimization, closed: closed);
      }
      reached[declaration] = optimized;
      pending.addAll(next.callees.where(bodies.containsKey));
    }
    final prepared = {for (final d in bodies.keys) d: ?reached[d]};
    if (!closed || !simplifies) return prepared;
    final folded = LeafInliner(prepared)
        .inlineDifferences(maxValues: _maxMirValues);
    if (folded.isEmpty) return prepared;
    _verifyPrepared(folded.values);
    prepared.addAll(folded);
    return _reachable(prepared, roots);
  }
}

Fragment _compileFunction(
  Target target,
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
}) => switch (target.architecture) {
  .x64 => x64.compileFunction(function, symbol, symbolOf, isolated: isolated),
  .arm64 => compileFunction(
    function,
    symbol,
    symbolOf,
    isolated: isolated,
    pageStarts: target == .macosArm64 ? const {heapState} : const {},
  ),
};

/// Inlining can leave the caller as the only reachable user of a tag.
bool _readsTags(MirFunction body) => body.blocks.any(
  (b) => b.definitions.any((d) => d.$2 is ClassTag || d.$2 is ReadTaggedField),
);
