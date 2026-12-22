part of 'allocation.dart';

/// References in the storage of a frame.
extension on RegisterAllocation {
  /// Makes the words at [offsets] roots at every collecting call that comes
  /// after the definition [start] in [block] on every path. What they hold is
  /// alive for that long, so nothing has to clear them.
  void _traceFrom(BasicBlock<WordOp> block, ValueId start, List<int> offsets) {
    void trace(ValueId call) => (traced[call] ??= {}).addAll(offsets);
    block.definitions
        .skipWhile((d) => d.$1 != start)
        .where(_collects)
        .forEach((d) => trace(d.$1));
    for (final next in _dominators.dominated(block.id).skip(1)) {
      _collections[next]?.forEach(trace);
    }
  }
}

bool _collects((ValueId, WordOp) definition) =>
    definition.$2 is CallOp && definition.$2.effects.collects;
