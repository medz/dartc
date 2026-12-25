part of '../dartc_optimize.dart';

/// Functions that only one call enters, which can move there.
extension SoleCalls on LeafInliner {
  /// Whether the call to [callee] is the only way into it, so that inlining
  /// moves the body and saves the call.
  bool _movable(StaticCall call, _Leaf callee) =>
      _uses[call.target] == 1 &&
      !roots.contains(call.target) &&
      !(callee.loops && (_counts[call.target]?.isCounted ?? false));

  /// Whether [body] has the only call of some function. What a loop of numbers
  /// calls stays as it is for threads to share.
  bool hasSoleCall(MirFunction body) =>
      !_scalars.contains(body.declaration) && body.blocks.any(_callsAlone);

  /// Moves the functions into [body] that nothing else calls. This comes last,
  /// as a call can become the only one after others moved or went away, and as
  /// no function takes in [body] any more.
  MirFunction inlineSole(MirFunction body, {required int maxValues}) {
    final named = _named(body);
    final next = _inline(
      named,
      maxValues,
      (call) => _uses[call.target] == 1 ? _leaf(call.target) : null,
      isLast: true,
    );
    return identical(next, named) ? body : next;
  }

  bool _callsAlone(BasicBlock<MirOp> block) =>
      !block.cold &&
      block.definitions.any(
        (d) => switch (d.$2) {
          final StaticCall call
              when _uses[call.target] == 1 && !block.catches(d.$1) =>
            switch (_leaf(call.target)) {
              final callee? => _movable(call, callee),
              null => false,
            },
          _ => false,
        },
      );
}

/// Whether a target can have two bodies for [body], as fused products are not
/// in every processor. A function that has none keeps its one body.
bool _multiplies(MirFunction body) =>
    body.blocks.any((b) => b.definitions.any((d) => d.$2 is DoubleProduct));
