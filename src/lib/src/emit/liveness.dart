import 'dart:math';

import 'package:dartc_compiler/graph.dart';
import 'package:dartc_compiler/lir.dart';

import 'selection.dart';

/// The positions where a value needs a location.
final class Interval(final LirValue value, final int start) {
  int end = start;

  int _lastBlock = -1;
  List<(int, int)>? _gaps;

  /// Whether the value must survive a call inside its range.
  bool crossesCall = false;

  /// Whether the value must survive a call of C, which may save registers
  /// where the collector cannot find them.
  bool crossesNative = false;

  /// Whether the value is used after a throw is caught.
  bool crossesThrow = false;

  /// How often the value is used, uses in loops counting more.
  int weight = 0;

  /// What keeping the value in a register saves for each position it holds.
  double get density => weight / (end - start + 1);

  /// Extends the range to [position], which is never before the current end.
  void extend(int position, int block) {
    if (block != _lastBlock) {
      if (_lastBlock >= 0 && block > _lastBlock + 1) {
        (_gaps ??= []).add((end, position));
      }
      _lastBlock = block;
    }
    end = position;
  }

  /// The parts of the live range, in position order.
  Iterable<(int, int)> get segments sync* {
    var first = start;
    for (final (before, after) in _gaps ?? const <(int, int)>[]) {
      yield (first, before);
      first = after;
    }
    yield (first, end);
  }

  /// Whether these values need their locations at a common position.
  bool overlaps(Interval other) {
    if (end < other.start || other.end < start) return false;
    final a = _gaps?.length ?? 0, b = other._gaps?.length ?? 0;
    if (a == 0) return other._touches(start, end);
    if (b == 0) return _touches(other.start, other.end);
    final fewer = a <= b ? this : other, more = a <= b ? other : this;
    for (final (first, last) in fewer.segments) {
      if (more._touches(first, last)) return true;
    }
    return false;
  }

  /// Whether any segment intersects the inclusive range [first] to [last].
  bool _touches(int first, int last) {
    if (end < first || start > last) return false;
    final gaps = _gaps;
    if (gaps == null) return true;
    var low = 0, high = gaps.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (gaps[mid].$1 < first) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low == 0 || gaps[low - 1].$2 <= last;
  }
}

/// Blocks in the order of their code and the live range of every value.
///
/// Those that are seldom come to are last, and otherwise in reverse postorder.
///
/// Instruction number n reads its operands at 2n and writes its result at
/// 2n + 1, so a result may reuse the location of an operand that dies there.
/// Block parameters are written at their block's first position.
final class Liveness(final LirFunction function, final Selection selection) {
  late final List<LirBlock> order;

  /// The values that should be where a value is.
  final related = <LirValue, List<LirValue>>{};
  final intervals = <LirValue, Interval>{};
  final _liveIn = <LirBlock, Set<LirValue>>{};
  final _liveAfter = <LirCall, List<LirValue>>{};

  this {
    final Map<LirBlock, int> weights;
    if (function.blocks.length == 1) {
      order = function.blocks;
      weights = const {};
    } else {
      final all = reversePostorder(
        function.entry,
        (block) => block.terminator!.edges.map((edge) => edge.target),
      );
      order = _orderOf(all);
      weights = _weights(all);
    }
    _solve();
    _buildIntervals(weights);
    _liveAfter.forEach((call, live) {
      final isNative = call is Call && call.symbol == callNativeSymbol;
      for (final value in live) {
        intervals[value]!
          ..crossesCall = true
          ..crossesNative |= isNative;
      }
    });
  }

  /// The values from earlier blocks that are used on paths from [block].
  Set<LirValue> liveIn(LirBlock block) => _liveIn[block]!;

  /// References that have to survive at least one call.
  Iterable<LirValue> get referencesAcrossCalls => [
    for (final interval in intervals.values)
      if (interval.crossesCall && interval.value.type == .ref) interval.value,
  ];

  /// The values that exist before [call] and are used after it.
  List<LirValue> liveAfter(LirCall call) => _liveAfter[call]!;

  static List<LirBlock> _orderOf(List<LirBlock> all) {
    final cold = <LirBlock>{};
    var invokes = false;
    for (final block in all.reversed) {
      final end = block.terminator!;
      if (end is Invoke) invokes = true;
      if (end is! Return && end.edges.every((e) => cold.contains(e.target))) {
        cold.add(block);
      }
    }
    // Only a handler can reach blocks left out of normal control flow.
    if (invokes) {
      final usual = {all.first}, pending = [all.first];
      while (pending.isNotEmpty) {
        final end = pending.removeLast().terminator!;
        for (final edge in end.edges) {
          if (end is Invoke && edge == end.onThrow) continue;
          if (usual.add(edge.target)) pending.add(edge.target);
        }
      }
      for (final block in all) {
        if (!usual.contains(block)) cold.add(block);
      }
    }
    cold.remove(all.first);
    if (cold.isEmpty) return all;
    return [
      ...all.where((block) => !cold.contains(block)),
      ...all.where(cold.contains),
    ];
  }

  /// Each loop around a use makes it count eight times as much.
  static Map<LirBlock, int> _weights(List<LirBlock> all) {
    final rank = <LirBlock, int>{};
    List<int>? changes;
    for (var i = 0; i < all.length; i++) {
      final block = all[i];
      rank[block] = i;
      for (final edge in block.terminator!.edges) {
        final target = rank[edge.target];
        if (target == null) continue;
        changes ??= List.filled(all.length + 1, 0);
        changes[target]++;
        changes[i + 1]--;
      }
    }
    if (changes == null) return const {};
    var depth = 0;
    for (final (i, block) in all.indexed) {
      depth += changes[i];
      rank[block] = 1 << 3 * min(depth, 6);
    }
    return rank;
  }

  void _read(Set<LirValue> live, List<LirValue> inputs) {
    for (final value in inputs) {
      if (!selection.isFolded(value)) live.add(value);
    }
  }

  /// Work backwards. A successor is already current unless its edge goes
  /// back in emission order. Revisit that edge only when its target gains
  /// live values. Sets only grow and each value is defined once.
  void _solve() {
    Map<LirBlock, int>? back;
    var restart = order.length - 1;
    while (restart >= 0) {
      var next = -1;
      for (var i = restart; i >= 0; i--) {
        final block = order[i], end = block.terminator!;
        final live = <LirValue>{};
        for (final edge in end.edges) {
          final incoming = _liveIn[edge.target];
          if (incoming == null) {
            (back ??= {})[edge.target] ??= i;
          } else {
            live.addAll(incoming);
          }
        }
        _read(live, selection.endInputsOf(end));
        for (final edge in end.edges) {
          _read(live, edge.arguments);
        }
        if (end is Invoke) _before(live, end.call);
        for (final instruction in block.instructions.reversed) {
          if (selection.isFolded(instruction)) continue;
          live.remove(instruction);
          _before(live, instruction);
        }
        live.removeAll(block.parameters);
        if (live.length != _liveIn[block]?.length) {
          _liveIn[block] = live;
          final source = back?[block];
          if (source != null && live.isNotEmpty && source > next) next = source;
        }
      }
      restart = next;
    }
  }

  /// After killing the result and before adding the operands, the remaining
  /// values are precisely those that must survive a call.
  void _before(Set<LirValue> live, LirInstruction instruction) {
    if (instruction is LirCall) {
      _liveAfter[instruction] = live.isEmpty
          ? const []
          : live.toList(growable: false);
    }
    _read(live, selection.inputsOf(instruction));
  }

  int _blockNumber = 0;
  int _useWeight = 1;

  Interval _include(LirValue value, int position) =>
      (intervals[value] ??= Interval(value, position))
        ..extend(position, _blockNumber);

  /// Includes [value] where an instruction reads or writes it.
  void _use(LirValue value, int position) =>
      _include(value, position).weight += _useWeight;

  void _useInputs(List<LirValue> values, int position) {
    for (final value in values) {
      if (!selection.isFolded(value)) _use(value, position);
    }
  }

  void _buildIntervals(Map<LirBlock, int> weights) {
    var position = 0;
    for (final (number, block) in order.indexed) {
      _blockNumber = number;
      _useWeight = weights[block] ?? 1;
      for (final value in _liveIn[block]!) {
        _include(value, position);
      }
      for (final value in block.parameters) {
        if (selection.isUsed(value)) _include(value, position);
      }
      for (final instruction in block.instructions) {
        position += 2;
        if (selection.isFolded(instruction)) continue;
        _useInputs(selection.inputsOf(instruction), position);
        if (selection.isUsed(instruction)) _use(instruction, position + 1);
      }
      position += 2;
      final end = block.terminator!;
      if (end is Invoke) {
        _useInputs(selection.inputsOf(end.call), position);
        position += 2;
      }
      _useInputs(selection.endInputsOf(end), position);
      for (final edge in end.edges) {
        final parameters = edge.target.parameters;
        final implicit = parameters.length - edge.arguments.length;
        final caught = end is Invoke && edge == end.onThrow;
        for (final (i, argument) in edge.arguments.indexed) {
          final parameter = parameters[implicit + i];
          (related[parameter] ??= []).add(argument);
          (related[argument] ??= []).add(parameter);
          if (selection.isFolded(argument)) continue;
          _use(argument, position);
          if (caught) intervals[argument]!.crossesThrow = true;
        }
      }
      for (final edge in end.edges) {
        final caught = end is Invoke && edge == end.onThrow;
        for (final value in _liveIn[edge.target]!) {
          final interval = _include(value, position);
          if (caught) interval.crossesThrow = true;
        }
      }
      position += 2;
    }
  }
}
