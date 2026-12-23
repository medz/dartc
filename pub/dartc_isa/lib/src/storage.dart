part of '../allocation.dart';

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

extension on RegisterAllocation {
  /// Where [value] is without a register. A word that came on the stack can
  /// stay there. A stack map names references only below the frame record.
  Location _memoryFor(ValueId value, Iterable<ValueId> others) {
    final i = references.contains(value)
        ? -1
        : function.parameters.indexOf(value);
    return i >= 0 && !incoming[i].isRegister
        ? incoming[i]
        : .inSlot(_slotFor(value, others));
  }

  /// A slot no value in [others] holds: preferably one a value passed to or
  /// from [value] along an edge holds, which leaves the edge nothing to move.
  int _slotFor(ValueId value, Iterable<ValueId> others) {
    final busy = {
      for (final other in others)
        if (_slotOf(other) case final slot?) ...{
          slot,
          if (wide.contains(other)) slot + 1,
        },
    };
    if (wide.contains(value)) {
      slots += 2;
      return slots - 2;
    }
    final partners = [
      for (final partner in _partners[value] ?? const <ValueId>[])
        ?_slotOf(partner),
    ];
    for (final slot in [...partners, for (var s = 0; s < slots; s++) s]) {
      if (!busy.contains(slot)) return slot;
    }
    return slots++;
  }

  /// The slot [value] lives in, if any.
  int? _slotOf(ValueId value) => _shelves[value] ?? locations[value]?.slot;
}
