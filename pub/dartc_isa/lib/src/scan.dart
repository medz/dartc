part of '../allocation.dart';

/// The scan that gives each value its place.
extension on RegisterAllocation {
  List<ValueId> _scanOrder() {
    // A value takes the same place whatever its number, if it is passed.
    final passed = {for (final (i, p) in function.parameters.indexed) p: i};
    int rank(ValueId v) => passed[v] ?? passed.length + v.index;
    return [
      for (var i = 0; i < _first.length; i++)
        if (_first[i] >= 0) ValueId(i),
    ]..sort((a, b) {
      final byStart = _first[a.index] - _first[b.index];
      if (byStart != 0) return byStart;
      // Give a block parameter with an incoming register the first
      // chance to keep it. A literal can be written anywhere.
      bool incoming(ValueId v) =>
          _partners[v]?.any(_hints.containsKey) ?? false;
      final x = incoming(a), y = incoming(b);
      if (x != y) return x ? -1 : 1;
      return rank(a).compareTo(rank(b));
    });
  }

  /// Gives each live value a register for its whole interval, or a slot. Where
  /// registers run out, what goes to slots is chosen for the whole function,
  /// and the scan starts again without those values.
  void _scan(Set<ValueId>? slotRoots) {
    final fixed = locations.copy(), captured = [...saved];
    final order = _scanOrder();
    if (!_allocate(order, slotRoots)) {
      _locations = fixed;
      saved
        ..clear()
        ..addAll(captured);
      _shelves.clear();
      _inSlots.clear();
      slots = 0;
      _allocate(order, slotRoots, spilled: _chooseSpills(slotRoots));
    }
    saved.sort();
  }

  /// Places the values in [order]. Without [spilled], it stops at the first one
  /// that finds no register, and tells whether there was none. With it, such a
  /// value or one that costs less to keep in a slot gives way. Values live
  /// across a call can use preserved registers unless their frame must describe
  /// them after control has passed to a native caller.
  bool _allocate(
    List<ValueId> order,
    Set<ValueId>? slotRoots, {
    Set<ValueId>? spilled,
  }) {
    final active = <ValueId>[];
    for (final value in order) {
      if (locations.containsKey(value)) continue;
      final start = _first[value.index];
      active.removeWhere((other) => _last[other.index] < start);
      if (slotRoots?.contains(value) == true) {
        locations[value] = .inSlot(_slotFor(value));
        continue;
      }
      if (spilled?.contains(value) == true) {
        locations[value] = _memoryFor(value);
        continue;
      }
      final others = active.where((other) => _meet(value, other)).toList();
      final pool = _poolOf(value), busy = _busy(value, others);
      final fixed = _divided(value);
      var register =
          _interruptions.containsKey(value) && !_preserve.contains(value)
          ? _interruptedRegister(value, pool, busy)
          : _registerFor(value, pool, busy);
      if (register == null) {
        if (spilled == null && pool.isNotEmpty) return false;
        register = _evict(value, pool.where((r) => !fixed.contains(r)), others);
        active.removeWhere((other) => !locations[other]!.isRegister);
      }
      if (register == null) {
        locations[value] = _memoryFor(value);
      } else {
        _take(value, register);
        active.add(value);
      }
    }
    return true;
  }

  /// Keeps [value] in [register], which the function saves if its caller
  /// needs it, and gives it a slot if a cold call changes the register.
  void _take(ValueId value, int register) {
    locations[value] = .inRegister(register);
    if (registers.preserves(register)) {
      if (!saved.contains(register)) saved.add(register);
    } else if (_losses(value, register) != 0) {
      _shelves[value] = _slotFor(value);
    }
  }
}
