part of '../allocation.dart';

/// The values that a block reads or passes on, in the order in which that was
/// found, each with the last point of the block that needs it.
final class _Reads() {
  final values = <ValueId>[];
  final _last = <int>[];

  /// Says where in [at] each value is, which another list may have changed.
  void place(Int32List at) {
    for (final (i, v) in values.indexed) {
      at[v.index] = i;
    }
  }

  /// Notes that the block needs [value] until [position]. Returns whether it
  /// was not known to need it at all.
  bool note(ValueId value, int position, Int32List at) {
    final i = at[value.index];
    if (i < values.length && values[i] == value) {
      _last[i] = position;
      return false;
    }
    at[value.index] = values.length;
    values.add(value);
    _last.add(position);
    return true;
  }
}

/// The values that are live at one point, in the order in which a walk
/// backwards finds them.
final class _LiveValues(final Int32List _at) {
  static const _removed = ValueId(-1);
  final _values = <ValueId>[];

  void clear() => _values.clear();

  bool _contains(ValueId value) {
    final i = _at[value.index];
    return i < _values.length && _values[i] == value;
  }

  void add(ValueId value) {
    if (_contains(value)) return;
    _at[value.index] = _values.length;
    _values.add(value);
  }

  void remove(ValueId value) {
    if (_contains(value)) _values[_at[value.index]] = _removed;
  }

  List<ValueId> get values {
    var length = 0;
    for (final value in _values) {
      if (value == _removed) continue;
      _at[value.index] = length;
      _values[length++] = value;
    }
    _values.length = length;
    return _values;
  }
}

/// The last points where blocks need each value: those of one value lie
/// together, in the order of the blocks.
final class _LastReads(final RegisterAllocation _plan) {
  late final Int32List _points;

  /// By number, where the points of each value end. Those of the value before
  /// it end where they start.
  late final _ends = Int32List(_plan.function.valueLimit);

  this {
    final blocks = _plan.function.blocks;
    for (final block in blocks) {
      for (final v in _plan._reads[block.id]!.values) {
        _ends[v.index]++;
      }
    }
    // Each end is where the next point of the value goes until it is there.
    var sum = 0;
    for (var i = 0; i < _ends.length; i++) {
      final count = _ends[i];
      _ends[i] = sum;
      sum += count;
    }
    _points = Int32List(sum);
    for (final block in blocks) {
      final reads = _plan._reads[block.id]!;
      for (final (i, v) in reads.values.indexed) {
        _points[_ends[v.index]++] = reads._last[i];
      }
    }
  }

  /// The last point where the block with the number [block] needs [value], or
  /// -1 if it does not.
  int of(ValueId value, int block) {
    var from = value.index == 0 ? 0 : _ends[value.index - 1];
    final end = _ends[value.index], start = _plan._start[block];
    for (var to = end; from < to;) {
      final middle = (from + to) >> 1;
      if (_points[middle] < start) {
        from = middle + 1;
      } else {
        to = middle;
      }
    }
    return from < end && _points[from] <= _plan._end[block]
        ? _points[from]
        : -1;
  }
}

extension on RegisterAllocation {
  /// Calls [each] with the values that [block] needs from others.
  void _forEachLiveIn(BlockId block, void Function(ValueId) each) {
    for (final value in _reads[block]!.values) {
      if (_origin[value.index] != block.index) each(value);
    }
  }

  /// Makes what a block needs from others live on every path to it.
  void _spread() {
    // A block takes from each edge only what came there since it last looked,
    // and each value once.
    final edges = function.blocks.expand((b) => b.end.edges).length;
    final seen = Int32List(edges);
    for (var changed = true; changed;) {
      changed = false;
      var number = 0;
      for (final block in function.blocks.reversed) {
        final reads = _reads[block.id]!;
        final own = block.id.index, end = _end[own];
        var isPlaced = false;
        for (final edge in block.end.edges) {
          final needed = _reads[edge.block]!.values;
          final first = seen[number], count = needed.length;
          seen[number++] = count;
          if (first == count) continue;
          if (!isPlaced) reads.place(_at);
          isPlaced = true;
          for (var i = first; i < count; i++) {
            final value = needed[i];
            if (_origin[value.index] == edge.block.index) continue;
            _extend(value, end);
            if (reads.note(value, end, _at) && _origin[value.index] != own) {
              changed = true;
            }
          }
        }
      }
    }
    for (final block in function.blocks) {
      _forEachLiveIn(block.id, (v) => _extend(v, _start[block.id.index]));
    }
  }
}
