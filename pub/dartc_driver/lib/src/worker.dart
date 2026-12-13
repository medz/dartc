part of '../dartc_driver.dart';

extension _WorkerInputs on ObjectPlan {
  /// Keep the original value count for batching, even if optimization
  /// removes functions or introduces native helpers.
  (List<MirFunction>, int) _workerInputs(
    List<Declaration> pending,
    Map<Declaration, MirFunction> bodies,
    bool simplifies,
    Map<Declaration, MirOp> constantResults,
  ) {
    final leaves = simplifies ? LeafInliner(bodies) : null;
    final reached = <Declaration, MirFunction>{};
    var values = 0;
    while (pending.isNotEmpty) {
      final declaration = pending.removeLast();
      if (reached.containsKey(declaration)) continue;
      final body = bodies[declaration]!;
      values += body.valueLimit;
      final next = (leaves?.inline(body, maxValues: _maxMirValues) ?? body)
          .foldCalls(constantResults);
      if (!identical(next, body)) {
        _verifyMir(next, .libraryOptimization, closed: true);
      }
      reached[declaration] = next;
      pending.addAll(next.callees.where(bodies.containsKey));
    }
    final original = [
      for (final declaration in bodies.keys) ?reached[declaration],
    ];
    return (original, values);
  }
}

Fragment _compileFunction(
  Target target,
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf,
) => switch (target.architecture) {
  .x64 => x64.compileFunction(function, symbol, symbolOf),
  .arm64 => compileFunction(
    function,
    symbol,
    symbolOf,
    pageStarts: target == .macosArm64 ? const {heapState} : const {},
  ),
};

/// The MIR and symbol bindings needed by one target worker.
final class _Batch(
  final Target target,
  final List<MirFunction> bodies,
  final Map<Declaration, String> symbols,
  final Map<String, String> literals,
  final Map<BindingWord, int> bindings,
  final bool simplifies,
  final bool needsClassTags,
  final HeapCalls heapCalls,
  final Map<Declaration, int>? signatures,
) {
  String symbol(Declaration declaration) =>
      symbols[declaration] ?? _serviceSymbol(declaration);

  (String?, List<Fragment>) compile() =>
      (Isolate.current.debugName, bodies.map(_compile).toList());

  Fragment _compile(MirFunction body) {
    final mir = simplifies ? body.optimize() : body;
    final checked = signatures;
    if (checked != null && !identical(mir, body)) {
      verifyMir(mir, .functionOptimization, checked, closed: true);
    }
    final lir = mir.lower(
      literal: (s) => literals[s]!,
      symbol: symbol,
      bindings: bindings,
      needsClassTags: needsClassTags,
      heapCalls: heapCalls,
    );
    if (checked != null) verifyLir(lir, checked);
    return _compileFunction(target, lir, symbols[body.declaration]!, symbol);
  }
}
