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

/// The values that were given one slot, and the last point that needs any.
final class _InSlot() {
  final values = <ValueId>[];
  var end = -1;

  void add(ValueId value, int last) {
    values.add(value);
    end = max(end, last);
  }
}

bool _collects((ValueId, WordOp) definition) =>
    definition.$2 is CallOp && definition.$2.effects.collects;

extension on RegisterAllocation {
  /// Where [value] is without a register. A word that came on the stack can
  /// stay there. A stack map names references only below the frame record.
  Location _memoryFor(ValueId value) {
    final i = references.contains(value)
        ? -1
        : function.parameters.indexOf(value);
    return i >= 0 && !incoming[i].isRegister
        ? incoming[i]
        : .inSlot(_slotFor(value));
  }

  /// A slot that no other value holds where [value] is needed: preferably one a
  /// value passed to or from [value] along an edge holds, which leaves the edge
  /// nothing to move. Of very many slots, the later ones are taken only once
  /// all their values are done.
  int _slotFor(ValueId value) {
    final isWide = wide.contains(value);
    final slot = isWide ? slots : _freeSlot(value);
    for (var i = slot; i <= (isWide ? slot + 1 : slot); i++) {
      if (i == slots) {
        slots++;
        _inSlots.add(_InSlot());
      }
      _inSlots[i].add(value, _last[value.index]);
    }
    return slot;
  }

  int _freeSlot(ValueId value) {
    final start = _first[value.index];
    bool isFree(int slot) =>
        _inSlots[slot].end < start ||
        !_inSlots[slot].values.any(
          (other) =>
              other != value &&
              _last[other.index] >= start &&
              _holds(other, slot) &&
              _meet(value, other),
        );
    for (final partner in _partners[value] ?? const <ValueId>[]) {
      if (_slotOf(partner) case final slot? when isFree(slot)) return slot;
    }
    for (var slot = 0; slot < slots; slot++) {
      if (slot < 256 ? isFree(slot) : _inSlots[slot].end < start) return slot;
    }
    return slots;
  }

  /// Whether [value] still has [slot], or half of it.
  bool _holds(ValueId value, int slot) => switch (_slotOf(value)) {
    final own? => slot == own || wide.contains(value) && slot == own + 1,
    null => false,
  };

  /// The slot [value] lives in, if any.
  int? _slotOf(ValueId value) => _shelves[value] ?? locations[value]?.slot;
}
