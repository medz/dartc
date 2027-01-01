part of '../allocation.dart';

/// A value that wants a register from one point of a block to another.
final class _Need(final ValueId value, final int from, final int to);

/// A point where the values of one kind are more than the registers that all of
/// them can have, and what its block needs.
final class _Shortage(
  final List<_Need> block,
  final int point,
  final int kind,
  final int excess,
);

/// The choice of the values that live in slots where registers run out.
extension on RegisterAllocation {
  /// Values that leave a register for every other one at each point, except
  /// where only the calls and divisions between two points stand in the way.
  ///
  /// The points are taken from the one that lacks most registers on. All values
  /// of a point pay what its cheapest one still costs, and that goes to a slot,
  /// so a value that is needed at many points is paid for by all of them. In
  /// the end, one goes back to a register where later choices made enough room.
  Set<ValueId> _chooseSpills(Set<ValueId>? slotRoots) {
    final crowds = _Crowds(this, slotRoots), chosen = <ValueId>{};
    final unpaid = Int64List.fromList(_accesses);
    for (final shortage in crowds.shortages) {
      final lacking = crowds.lackingAt(shortage);
      if (lacking <= 0) continue;
      final left = [
        for (final v in crowds.at(shortage))
          if (!chosen.contains(v)) v,
      ];
      // What all of them pay leaves their order as it is.
      final order = [for (var i = 0; i < left.length; i++) i]
        ..sort((i, j) {
          final a = left[i], b = left[j];
          final byCost = unpaid[a.index] - unpaid[b.index];
          if (byCost != 0) return byCost;
          final byReach = crowds.reach(b) - crowds.reach(a);
          return byReach != 0 ? byReach : i - j;
        });
      final paid = unpaid[left[order[lacking - 1]].index];
      for (final i in order.take(lacking)) {
        chosen.add(left[i]);
        crowds.add(left[i], -1);
      }
      for (final v in left) {
        unpaid[v.index] -= paid;
      }
    }
    for (final v in chosen.toList().reversed) {
      if (crowds.hasRoomFor(v)) {
        chosen.remove(v);
        crowds.add(v, 1);
      }
    }
    return chosen;
  }

  /// What it costs to keep each value in a slot: a store or load counts once,
  /// and again if it takes an instruction of its own, as often as it runs. By
  /// number.
  Int64List _countAccesses() {
    final accesses = Int64List(function.valueLimit);
    final runs = _countRuns();
    for (final block in function.blocks) {
      final times = runs[block.id.index];
      void once(ValueId v) => accesses[v.index] += times;
      void twice(ValueId v) => accesses[v.index] += 2 * times;
      for (final (id, op) in block.definitions) {
        if (!needed(id, op)) continue;
        op is CopyI64 || op is CallOp ? once(id) : twice(id);
        for (final input in op.inputs) {
          _forEachRead(input, registers.readsSlot(op, input) ? once : twice);
        }
      }
      switch (block.end) {
        case Branch(:final condition):
          _forEachRead(condition, once);
        case Return(:final inputs):
          for (final input in inputs) {
            _forEachRead(input, once);
          }
        case Jump() || Catch() || Stop() || Unreachable():
          break;
      }
      for (final edge in block.end.edges) {
        for (final (i, v) in edge.arguments.indexed) {
          final parameter = blockParameters[edge.block]![i];
          if (v == parameter) continue;
          once(parameter);
          _forEachRead(v, once);
        }
      }
    }
    return accesses;
  }

  /// An estimate of how often each block runs, by its number, if a cold one
  /// runs once. A loop makes sixteen trips, and the ways that a block can go on
  /// without leaving a loop are equally likely.
  Int64List _countRuns() {
    final runs = Int64List(function.blockLimit);
    final fromLoops = Int64List(function.blockLimit);
    final table = function.blockTable, tree = _dominators;
    final entered = <Set<BlockId>, int>{};
    runs[tree.order.first.index] = 1 << 12;
    for (final id in tree.order) {
      final block = table[id]!, loops = tree.around(id);
      var times = block.cold ? 1 : max(1, runs[id.index] + fromLoops[id.index]);
      if (tree.loops[id] case final loop?) {
        entered[loop] = times;
        if (!block.cold) times = min(times << 4, 1 << 44);
      }
      runs[id.index] = times;
      final next = [
        for (final Edge(block: target) in block.end.edges)
          if (!table[target]!.cold) target,
      ];
      bool stays(BlockId target) =>
          loops.isEmpty || loops.last.contains(target);
      final ways = next.where(stays).length;
      for (final target in next) {
        if (stays(target)) {
          final returns = tree.loops[target]?.contains(id) ?? false;
          if (!returns) runs[target.index] += times ~/ ways;
        } else {
          final loop = loops.firstWhere((loop) => !loop.contains(target));
          fromLoops[target.index] = max(
            fromLoops[target.index],
            entered[loop]!,
          );
        }
      }
    }
    return runs;
  }
}

/// How many values want a register at each point of a function, by kind: words,
/// words that calls must preserve, the same of doubles, and words that at least
/// a call which changes few registers interrupts. A walk backwards through each
/// block finds where it needs each value.
final class _Crowds(
  final RegisterAllocation _plan,
  final Set<ValueId>? _slotRoots,
) {
  /// The points where registers are short, first those that lack most.
  final shortages = <_Shortage>[];
  final needs = <ValueId, List<_Need>>{};
  final _reaches = <ValueId, int>{};

  /// By point and kind, how many more values there are than registers.
  final _excess = <int>[];
  final _counts = Int32List(_kinds);
  late final _rooms = [
    _plan.registers.words.length,
    _plan.registers.preserved.length,
    _plan.registers.doubles.length,
    _plan.registers.preservedDoubles.length,
    _plan._wordsLeft(),
  ];
  static const _kinds = 5;

  /// By number, the kinds of each value, a bit for each, once they are known,
  /// and the point from which the block needs it, or -1.
  late final _sorts = Uint8List(_plan.function.valueLimit);
  late final _from = _plan._points();
  late final _divides = _plan._divides.toSet();
  static const _known = 1 << _kinds;

  this {
    _plan.function.blocks.forEach(_walk);
    shortages.sort((a, b) {
      final byExcess = b.excess - a.excess;
      if (byExcess != 0) return byExcess;
      return a.point != b.point ? a.point - b.point : a.kind - b.kind;
    });
  }

  int get _points => _excess.length ~/ _kinds;

  bool _isOf(ValueId v, int kind) => _sorts[v.index] >> kind & 1 != 0;

  /// The kinds of [v], or none if it has a place or no register would do.
  int _sortOf(ValueId v) {
    if (_plan.locations.containsKey(v) ||
        _slotRoots?.contains(v) == true ||
        _plan._poolOf(v).isEmpty) {
      return _known;
    }
    final kept = _plan._preserve.contains(v);
    if (_plan.doubles.contains(v)) return _known | (kept ? 12 : 4);
    return switch (_plan._warmCalls) {
          final calls? when kept || calls.containsKey(v) => _known | 16,
          _ => _known,
        } |
        (kept ? 3 : 1);
  }

  void _walk(BasicBlock<WordOp> block) {
    final open = <ValueId>[], here = <_Need>[];
    void enter(ValueId v) {
      final i = v.index;
      if (_from[i] >= 0) return;
      if (_sorts[i] == 0) _sorts[i] = _sortOf(v);
      if (_sorts[i] == _known) return;
      _from[i] = _points;
      open.add(v);
      for (var kind = 0; kind < _kinds; kind++) {
        if (_isOf(v, kind)) _counts[kind]++;
      }
    }

    void leave(ValueId v) {
      final from = _from[v.index];
      if (from < 0) return;
      _from[v.index] = -1;
      for (var kind = 0; kind < _kinds; kind++) {
        if (_isOf(v, kind)) _counts[kind]--;
      }
      if (from == _points) return;
      final need = _Need(v, from, _points - 1);
      here.add(need);
      (needs[v] ??= []).add(need);
    }

    void mark({int taken = 0}) {
      final point = _points;
      for (var kind = 0; kind < _kinds; kind++) {
        final excess = _counts[kind] - _rooms[kind] + (kind == 0 ? taken : 0);
        _excess.add(excess);
        if (excess > 0) {
          shortages.add(_Shortage(here, point, kind, excess));
        }
      }
    }

    final definitions = block.definitions;
    for (final edge in block.end.edges) {
      _plan._forEachLiveIn(edge.block, enter);
    }
    _plan._readAtEnd(block.end, enter);
    for (var i = definitions.length - 1; i >= 0; i--) {
      final (id, op) = definitions[i];
      final needed = _plan.needed(id, op);
      if (needed && _plan.uses(id) != 0) {
        if (!_plan._comparedInMemory.contains(id)) enter(id);
        mark();
      }
      leave(id);
      if (!needed) continue;
      for (final input in op.inputs) {
        _plan._forEachRead(input, enter);
      }
      final position = _plan._start[block.id.index] + 1 + 2 * i;
      if (_divides.contains(position)) mark(taken: 2);
    }
    for (final p in block.parameters) {
      if (_plan.uses(p) != 0) enter(p);
    }
    mark();
    open.forEach(leave);
  }

  /// The values of the kind that lacks registers at that point.
  List<ValueId> at(_Shortage shortage) => [
    for (final _Need(:value, :from, :to) in shortage.block)
      if (from <= shortage.point &&
          shortage.point <= to &&
          _isOf(value, shortage.kind))
        value,
  ];

  int lackingAt(_Shortage shortage) =>
      _excess[_kinds * shortage.point + shortage.kind];

  /// At how many points [value] is needed.
  int reach(ValueId value) => _reaches[value] ??= needs[value]!.fold(
    0,
    (sum, need) => sum + need.to - need.from + 1,
  );

  /// Notes that [change] more values want a register wherever [value] does.
  void add(ValueId value, int change) {
    for (final _Need(:from, :to) in needs[value]!) {
      for (var kind = 0; kind < _kinds; kind++) {
        if (!_isOf(value, kind)) continue;
        for (var point = from; point <= to; point++) {
          _excess[_kinds * point + kind] += change;
        }
      }
    }
  }

  /// Whether [value] can have a register wherever it wants one.
  bool hasRoomFor(ValueId value) {
    for (final _Need(:from, :to) in needs[value]!) {
      for (var kind = 0; kind < _kinds; kind++) {
        if (!_isOf(value, kind)) continue;
        for (var point = from; point <= to; point++) {
          if (_excess[_kinds * point + kind] >= 0) return false;
        }
      }
    }
    return true;
  }
}
