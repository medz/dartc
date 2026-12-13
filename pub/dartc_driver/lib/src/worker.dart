part of '../dartc_driver.dart';

extension _Dispatch on ObjectPlan {
  Future<List<Fragment>> _dispatch(
    List<MirFunction> ordered,
    int count,
    Map<BindingWord, int> bindings,
    bool simplifies,
    bool needsClassTags,
    HeapCalls heapCalls,
    void Function(String?, List<Fragment>)? onBatch,
  ) async {
    Future<List<Fragment>> run(int index) async {
      final bodies = count == 1
          ? ordered
          : [for (var i = index; i < ordered.length; i += count) ordered[i]];
      final names = count == 1
          ? symbols
          : <Declaration, String>{
              for (final body in bodies)
                body.declaration: symbols[body.declaration]!,
              for (final body in bodies)
                for (final callee in body.callees) callee: ?symbols[callee],
            };
      final batch = _Batch(
        target,
        bodies,
        names,
        _literals,
        bindings,
        simplifies,
        needsClassTags,
        heapCalls,
        _signatures,
      );
      final (worker, fragments) = await Isolate.run(
        batch.compile,
        debugName: 'dartc-worker-${index + 1}',
      );
      onBatch?.call(worker, fragments);
      return fragments;
    }

    if (count == 1) return run(0);
    final batches = await Future.wait([for (var i = 0; i < count; i++) run(i)]);
    return [
      for (var i = 0; i < ordered.length; i++) batches[i % count][i ~/ count],
    ];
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
