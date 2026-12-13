part of '../dartc_driver.dart';

extension _Codegen on ObjectPlan {
  /// Keep declaration order when inlining removes unreachable callees.
  List<MirFunction> _prepare(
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
    return [for (final declaration in bodies.keys) ?reached[declaration]];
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
