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
        ? {
            consoleLine: 1,
            decimalLine: 1,
            argumentAt: 2,
            parseArgument: 2,
            commandError: 1,
            findProperty: 2,
            detachEvents: 2,
            detachResources: 2,
            registerResource: 1,
            accountExternal: 1,
            nativeAllocate: 1,
            nativeFree: 1,
            getConsoleHook: 0,
            setConsoleHook: 1,
            decimalText: 2,
            allocateObject: 2,
            allocateBytes: 2,
            rememberStore: 1,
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

  CompiledCode _compile(
    Iterable<Declaration> roots,
    Map<Declaration, MirFunction> bodies, {
    Map<BindingWord, int> bindings = const {},
    Map<Declaration, MirOp> constantResults = const {},
    bool usesHeap = false,
    InitialGrant? grant,
    SsaCodeContract? contract,
    bool persistent = false,
    bool argumentVector = false,
    bool checkBridgeStack = false,
    bool everyAllocation = false,
    bool transfers = false,
    Map<String, int> isolated = const {},
  }) {
    final prepared = checkBridgeStack
        ? bodies
        : _prepare(roots.toList(), bodies, constantResults);
    final ordered = prepared.values.toList();
    final needsClassTags = !simplifies || ordered.any(_readsTags);
    final heapCalls = usesHeap
        ? _heapCalls(
            prepared,
            imports: checkBridgeStack ? imports.keys : const [],
          )
        : noHeapCalls;
    if (checkBridgeStack) _verifyPrepared(ordered);
    final (scheduled, helpers) = parallel.maximum == 0
        ? (ordered, const <Fragment>[])
        : _parallelize(
            ordered,
            contract == null
                ? roots
                : roots.followedBy(contract.requiredBodies),
            transfers: transfers,
            checkBridgeStack: checkBridgeStack,
            persistent: persistent,
          );
    String symbol(Declaration id) =>
        symbols[id] ?? imports[id] ?? _serviceSymbol(id);
    final functions = _render(scheduled, persistent && !checkBridgeStack);
    final closed = persistent ? heapCalls : noHeapCalls;
    final inputs = !simplifies || checkBridgeStack || everyAllocation
        ? null
        : CallInputs(functions, roots, closed: closed);
    final arities = inputs?.arities(_signatures) ?? _signatures;
    Fragment emit(MirFunction body) {
      final lir = body.lower(
        literal: (s) => _literals[s]!,
        symbol: symbol,
        bindings: bindings,
        needsClassTags: needsClassTags,
        argumentVector: argumentVector,
        everyAllocation: everyAllocation,
        heapCalls: heapCalls,
        inputs: inputs,
      );
      if (arities case final checked?) verifyLir(lir, checked);
      grant?.inspect(lir);
      return _compileFunction(
        target,
        lir,
        symbols[body.declaration]!,
        symbol,
        isolated: isolated,
      );
    }

    return (
      fragments: [...functions.map(emit), ...helpers],
      imports: {
        if (helpers.isNotEmpty) ...[
          for (final d in _threadImports.keys) d.name,
          if (transfers) moveBytes.name,
          if (persistent) onProcessExit.name,
        ],
      },
    );
  }

  List<MirFunction> _render(List<MirFunction> functions, bool command) {
    if (!command || !simplifies) return functions;
    final render = decimalOutputs(functions);
    if (render.isEmpty) return functions;
    _verifyPrepared(render.values);
    return [for (final f in functions) render[f.declaration] ?? f];
  }

  /// Keep declaration order when inlining removes unreachable callees.
  Map<Declaration, MirFunction> _prepare(
    List<Declaration> pending,
    Map<Declaration, MirFunction> bodies,
    Map<Declaration, MirOp> constantResults, {
    bool closed = true,
  }) {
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
    return {for (final d in bodies.keys) d: ?reached[d]};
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
