part of '../dartc_optimize.dart';

/// Functions that are called once only after others moved or went away.
extension SoleCalls on LeafInliner {
  /// Whether [body] has the only call of some function, which another
  /// [inline] can move there. It saves one call for all of [body] again, so a
  /// large one is not worth the time. What a loop of numbers calls stays as it
  /// is for threads to share.
  bool hasSoleCall(MirFunction body) =>
      !_scalars.contains(body.declaration) &&
      body.valueLimit <= _mostRepeated &&
      body.blocks.any(_callsAlone);

  static const _mostRepeated = 256;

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
