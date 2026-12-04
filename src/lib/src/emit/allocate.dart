import 'dart:collection';

import 'package:dartc_compiler/lir.dart';

import 'liveness.dart';

/// Where a value lives.
sealed class const Location();

/// The separate sets of registers for words and for doubles.
enum RegisterBank() {
  word,
  float;

  /// The registers holding values of [type].
  factory of(LirType type) => type == .f64 ? float : word;
}

/// A machine register, numbered as the target encodes it.
final class const InRegister(final RegisterBank bank, final int number)
    extends Location {
  @override
  bool operator ==(Object other) =>
      other is InRegister && other.bank == bank && other.number == number;
  @override
  int get hashCode => Object.hash(bank, number);
  @override
  String toString() => '${bank.name}$number';
}

/// A word that is not stored.
final class const IsConstant(final int value) extends Location {
  @override
  bool operator ==(Object other) => other is IsConstant && other.value == value;
  @override
  int get hashCode => value.hashCode;
  @override
  String toString() => '#$value';
}

/// The words of a stack frame.
enum StackArea() {
  /// Arguments beyond the registers, written by the caller.
  incoming,

  /// Values without a register.
  spill,

  /// Arguments beyond the registers for a call made here.
  outgoing,
}

/// The [index]-th word of a stack area.
final class const OnStack(final StackArea area, final int index)
    extends Location {
  @override
  bool operator ==(Object other) =>
      other is OnStack && other.area == area && other.index == index;
  @override
  int get hashCode => Object.hash(area, index);
  @override
  String toString() => '${area.name}$index';
}

/// The registers of one bank a target offers to values.
final class const RegisterSet({
  /// Destroyed by every call.
  required final List<int> volatile,

  /// Preserved by every call.
  required final List<int> preserved,
});

/// Nonoverlapping segments of values assigned to the same register.
final class _Occupants() {
  Interval? _only;
  SplayTreeMap<int, (int, Interval)>? _ranges;

  /// Whether an interval whose envelope is still active uses the register.
  bool covers(int start) {
    final ranges = _ranges;
    if (ranges == null) return (_only?.end ?? -1) >= start;
    final last = ranges.lastKey();
    if (last != null && ranges[last]!.$1 >= start) return true;
    _ranges = null;
    return false;
  }

  /// A candidate conflicts with zero, one, or more assigned values.
  ({Interval? one, bool many}) conflict(Interval current) {
    final ranges = _ranges;
    if (ranges == null) {
      final old = _only;
      return (
        one: old != null && old.overlaps(current) ? old : null,
        many: false,
      );
    }
    for (
      var first = ranges.firstKey();
      first != null;
      first = ranges.firstKey()
    ) {
      if (ranges[first]!.$1 >= current.start) break;
      ranges.remove(first);
    }
    Interval? one;
    for (final (start, end) in current.segments) {
      var position = ranges.lastKeyBefore(start + 1);
      if (position == null || ranges[position]!.$1 < start) {
        position = ranges.firstKeyAfter(start);
      }
      while (position != null && position <= end) {
        final value = ranges[position]!.$2;
        if (one != null && one != value) return (one: null, many: true);
        one = value;
        position = ranges.firstKeyAfter(position);
      }
    }
    return (one: one, many: false);
  }

  void add(Interval value) {
    final old = _only;
    if (_ranges == null && (old == null || old.end < value.start)) {
      _only = value;
      return;
    }
    final ranges = _ranges ??= SplayTreeMap<int, (int, Interval)>();
    if (old != null) {
      _put(ranges, old);
      _only = null;
    }
    _put(ranges, value);
  }

  static void _put(SplayTreeMap<int, (int, Interval)> ranges, Interval value) {
    for (final (first, last) in value.segments) {
      ranges[first] = (last, value);
    }
  }

  void remove(Interval value) {
    if (_ranges case final ranges?) {
      for (final (first, _) in value.segments) {
        ranges.remove(first);
      }
    } else {
      _only = null;
    }
  }
}

/// One location for each value's whole life.
final class Allocation(
  final Liveness liveness,
  final Map<RegisterBank, RegisterSet> registers, [
  final Set<LirValue> _nonHeap = const {},

  /// The registers where calls and returns want or leave values.
  final Map<LirValue, List<int>> _wanted = const {},
]) {
  final locations = <LirValue, Location>{};

  /// Where values in registers are on the stack, too.
  final homes = <LirValue, OnStack>{};
  static const _firstSlot = OnStack(.spill, 0);
  int spillCount = 0;

  this {
    _scan();
  }

  /// Visits intervals by start, evicting the one that saves least.
  void _scan() {
    final intervals = liveness.intervals.values.toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    final available = {
      for (final MapEntry(key: bank, value: set) in registers.entries)
        bank: [...set.volatile, ...set.preserved],
    };
    final inUse = {
      for (final MapEntry(:key, :value) in available.entries)
        key: List<_Occupants?>.filled(
          1 + value.fold(0, (largest, r) => r > largest ? r : largest),
          null,
        ),
    };
    for (final current in intervals) {
      if (current.crossesThrow) {
        _spill(current);
        continue;
      }
      final bank = RegisterBank.of(current.value.type!);
      final active = inUse[bank]!, set = registers[bank]!;
      final usable = current.crossesCall ? set.preserved : available[bank]!;
      final register = _pick(current, usable, active);
      if (register == null) {
        _spill(current);
      } else {
        (active[register] ??= _Occupants()).add(current);
        _take(current, bank, register);
      }
    }
    if (spillCount > 1) _assignSlots(intervals);
  }

  int? _pick(Interval current, List<int> usable, List<_Occupants?> active) {
    final related = liveness.related[current.value] ?? const <LirValue>[];
    // Keep the ordinary linear-scan choice when there is a free register.
    // Inspect lifetime gaps only to avoid spilling at this position.
    for (final number in _wanted[current.value] ?? const <int>[]) {
      if (usable.contains(number) &&
          active[number]?.covers(current.start) != true) {
        return number;
      }
    }
    for (final value in related) {
      if (locations[value] case InRegister(:final number)
          when usable.contains(number) &&
              active[number]?.covers(current.start) != true) {
        return number;
      }
    }
    for (final number in usable) {
      if (active[number]?.covers(current.start) != true) return number;
    }

    final none = (one: null as Interval?, many: false);
    for (final value in related) {
      if (locations[value] case InRegister(:final number)
          when usable.contains(number) &&
              (active[number]?.conflict(current) ?? none) == none) {
        return number;
      }
    }
    Interval? victim;
    int? register;
    for (final number in usable) {
      final (:one, :many) = active[number]?.conflict(current) ?? none;
      if (many) continue;
      if (one == null) return number;
      if (one.density >= (victim ?? current).density) continue;
      victim = one;
      register = number;
    }
    if (victim != null) {
      active[register!]!.remove(victim);
      _spill(victim);
    }
    return register;
  }

  /// Reuses a spill or root slot once its interval ends. Parallel edge moves
  /// run one register bank at a time, so each bank owns its slots.
  void _assignSlots(List<Interval> intervals) {
    final stacked = [
      for (final interval in intervals)
        if (homes.containsKey(interval.value) ||
            locations[interval.value] is OnStack)
          interval,
    ];
    final ending = [...stacked]..sort((a, b) => a.end.compareTo(b.end));
    final words = <OnStack>[], floats = <OnStack>[];
    List<OnStack> free(LirValue value) => value.type == .f64 ? floats : words;
    var expired = 0;
    spillCount = 0;
    for (final current in stacked) {
      while (ending[expired].end < current.start) {
        final old = ending[expired++].value;
        free(old).add(homes[old] ?? locations[old]! as OnStack);
      }
      final value = current.value, available = free(value);
      final slot = available.isEmpty
          ? OnStack(.spill, spillCount++)
          : available.removeLast();
      if (locations[value] is OnStack) {
        locations[value] = slot;
      } else {
        homes[value] = slot;
      }
    }
  }

  void _take(Interval interval, RegisterBank bank, int register) {
    locations[interval.value] = InRegister(bank, register);
    // The collector looks for references only on the stack. It does not move
    // objects, so they are in registers as well.
    if (interval.crossesCall &&
        interval.value.type == .ref &&
        !_nonHeap.contains(interval.value)) {
      homes[interval.value] = _firstSlot;
      spillCount++;
    }
  }

  void _spill(Interval interval) {
    if (homes.remove(interval.value) == null) spillCount++;
    locations[interval.value] = _firstSlot;
  }
}
