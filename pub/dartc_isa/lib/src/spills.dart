part of '../allocation.dart';

/// More values than there are registers for them, which are needed at one point.
typedef _Shortage = ({List<ValueId> live, int excess, int place});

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
    final shortages = _shortages(slotRoots)
      ..sort((a, b) {
        final byExcess = b.excess - a.excess;
        return byExcess != 0 ? byExcess : a.place - b.place;
      });
    final at = <ValueId, List<int>>{};
    for (final (i, (:live, excess: _, place: _)) in shortages.indexed) {
      for (final v in live) {
        (at[v] ??= []).add(i);
      }
    }
    final lacking = [
      for (final (live: _, :excess, place: _) in shortages) excess,
    ];
    final unpaid = {for (final v in at.keys) v: _accesses[v] ?? 0};
    final chosen = <ValueId>{};
    for (final (i, (:live, excess: _, place: _)) in shortages.indexed) {
      while (lacking[i] > 0) {
        final left = live.where((v) => !chosen.contains(v));
        final next = left.reduce((a, b) {
          final byCost = unpaid[a]! - unpaid[b]!;
          final order = byCost != 0 ? byCost : at[b]!.length - at[a]!.length;
          return order <= 0 ? a : b;
        });
        final paid = unpaid[next]!;
        for (final v in left) {
          unpaid[v] = unpaid[v]! - paid;
        }
        chosen.add(next);
        for (final point in at[next]!) {
          lacking[point]--;
        }
      }
    }
    for (final v in chosen.toList().reversed) {
      if (at[v]!.every((point) => lacking[point] < 0)) {
        chosen.remove(v);
        for (final point in at[v]!) {
          lacking[point]++;
        }
      }
    }
    return chosen;
  }

  /// The points where more values are needed than the registers that all of them
  /// can have. A walk backwards through each block finds what is needed.
  List<_Shortage> _shortages(Set<ValueId>? slotRoots) {
    final shortages = <_Shortage>[];
    void check(List<ValueId> live, int room) {
      final excess = live.length - room;
      if (excess > 0) {
        shortages.add((live: live, excess: excess, place: shortages.length));
      }
    }

    final divided = registers.division == null ? 0 : 2;
    void checkAll(Set<ValueId> live, {bool divides = false}) {
      final words = <ValueId>[], keptWords = <ValueId>[];
      final floating = <ValueId>[], keptFloating = <ValueId>[];
      for (final v in live) {
        if (locations.containsKey(v) || slotRoots?.contains(v) == true) {
          continue;
        }
        if (_poolOf(v).isEmpty) continue;
        final kept = _preserve.contains(v), isDouble = doubles.contains(v);
        (isDouble ? floating : words).add(v);
        if (kept) (isDouble ? keptFloating : keptWords).add(v);
      }
      check(words, registers.words.length - (divides ? divided : 0));
      check(keptWords, registers.preserved.length);
      check(floating, registers.doubles.length);
      check(keptFloating, registers.preservedDoubles.length);
    }

    for (final block in function.blocks) {
      final live = {
        for (final edge in block.end.edges) ..._liveIn[edge.block]!,
        ..._transferReads(block.end),
      };
      for (final (id, op) in block.definitions.reversed) {
        final isNeeded = needed(id, op);
        if (isNeeded && uses(id) != 0 && !_comparedInMemory.contains(id)) {
          live.add(id);
          checkAll(live);
        }
        live.remove(id);
        if (!isNeeded) continue;
        live.addAll(op.inputs.expand(_read));
        if (op is DivideI64 || op is MultiplyHighI64) {
          checkAll(live, divides: true);
        }
      }
      live.addAll(block.parameters.where((p) => uses(p) != 0));
      checkAll(live);
    }
    return shortages;
  }

  /// What it costs to keep each value in a slot: a store or load counts once,
  /// and again if it takes an instruction of its own, as often as it runs.
  Map<ValueId, int> _countAccesses() {
    final accesses = <ValueId, int>{};
    final runs = _countRuns();
    for (final block in function.blocks) {
      final times = runs[block.id.index];
      void count(ValueId v, {required bool alone}) =>
          accesses[v] = (accesses[v] ?? 0) + (alone ? 2 * times : times);
      for (final (id, op) in block.definitions) {
        if (!needed(id, op)) continue;
        count(id, alone: op is! CopyI64 && op is! CallOp);
        for (final input in op.inputs) {
          final alone = !registers.readsSlot(op, input);
          for (final v in _read(input)) {
            count(v, alone: alone);
          }
        }
      }
      final end = switch (block.end) {
        Branch(:final condition) => _read(condition),
        Return(:final inputs) => inputs.expand(_read),
        Jump() || Catch() || Stop() || Unreachable() => const <ValueId>[],
      };
      for (final v in end) {
        count(v, alone: false);
      }
      for (final edge in block.end.edges) {
        for (final (i, v) in edge.arguments.indexed) {
          final parameter = blockParameters[edge.block]![i];
          if (v == parameter) continue;
          for (final v in [parameter, ..._read(v)]) {
            count(v, alone: false);
          }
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
