part of 'allocation.dart';

/// References in the storage of a frame.
extension on RegisterAllocation {
  /// Makes the words at [offsets] roots at every collecting call that can
  /// follow the definition [start] in [block]. What they hold is alive for
  /// that long, so nothing has to clear them.
  void _traceFrom(BasicBlock<WordOp> block, ValueId start, List<int> offsets) {
    void trace(Iterable<(ValueId, WordOp)> definitions) {
      for (final (id, op) in definitions) {
        if (op is CallOp && op.effects.collects) {
          (traced[id] ??= {}).addAll(offsets);
        }
      }
    }

    trace(block.definitions.skipWhile((d) => d.$1 != start));
    final seen = <BlockId>{}, pending = [...block.end.edges];
    while (pending.isNotEmpty) {
      final id = pending.removeLast().block;
      if (!seen.add(id)) continue;
      final next = _blocks[id]!;
      trace(next.definitions);
      pending.addAll(next.end.edges);
    }
  }
}
