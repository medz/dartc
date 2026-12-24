part of '../allocation.dart';

/// The registers in [saved] in the order in which a throw loads those that a
/// frame saved. Most frames save a few of the first. So the second one, the
/// third, the fifth and so on first ask whether the frame may be done.
Iterable<({int index, bool mayEnd})> restoreOrder(int saved) sync* {
  var count = 0;
  for (var i = 0; i < saved.bitLength; i++) {
    if (saved >> i & 1 == 0) continue;
    yield (index: i, mayEnd: count > 0 && count & count - 1 == 0);
    count++;
  }
}

/// The handler of each call that has one.
Map<ValueId, Edge> _handlersOf(LirFunction function) => {
  for (final BasicBlock(:end) in function.blocks)
    if (end case Catch(:final call, :final handler)) call: handler,
};

Set<BlockId> _onlyCaught(LirFunction function) {
  final handlers = <BlockId>{}, others = <BlockId>{};
  for (final BasicBlock(:end) in function.blocks) {
    if (end case Catch(:final next, :final handler)) {
      handlers.add(handler.block);
      others.add(next.block);
    } else {
      others.addAll(end.edges.map((e) => e.block));
    }
  }
  return handlers.difference(others);
}

extension Throwing on RegisterAllocation {
  /// Whether [call] with [id] is a throw that this function does not catch. Its
  /// search can start at the caller if the saved registers are back before.
  bool throwsOutward(ValueId id, CallDirect call) =>
      call.target == throwObject && stops.contains(id);
}
