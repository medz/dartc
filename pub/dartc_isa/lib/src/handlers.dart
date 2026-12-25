part of '../allocation.dart';

/// The registers in [saved] in the order in which a throw loads those that a
/// frame saved.
List<int> restoreOrder(int saved) => [
  for (var i = 0; i < saved.bitLength; i++)
    if (saved >> i & 1 != 0) i,
];

/// Whether a throw asks if the frame is done before the register at [place].
/// Most frames save a few of the first. So the second one, the third, the fifth
/// and so on ask.
bool mayEndAt(int place) => place > 0 && place & place - 1 == 0;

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
