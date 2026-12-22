part of 'allocation.dart';

/// References in the storage of a frame.
extension on RegisterAllocation {
  /// Makes the words at [offsets] roots at every collecting call that comes
  /// after the definition [start] in [block] on every path. What they hold is
  /// alive for that long, so nothing has to clear them.
  void _traceFrom(BasicBlock<WordOp> block, ValueId start, List<int> offsets) {
    void trace(Iterable<(ValueId, WordOp)> definitions) {
      for (final (id, op) in definitions) {
        if (op is CallOp && op.effects.collects) {
          (traced[id] ??= {}).addAll(offsets);
        }
      }
    }

    trace(block.definitions.skipWhile((d) => d.$1 != start));
    for (final next in function.blocks) {
      if (next != block &&
          _dominators.reaches(next.id) &&
          _dominators.dominates(block.id, next.id)) {
        trace(next.definitions);
      }
    }
  }
}
