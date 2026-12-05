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
  final List<LirBlock> order = _orderOf(function);
  late final Map<LirBlock, int> _depths = _depthsOf(function);

  /// The values that should be where a value is.
  final related = <LirValue, List<LirValue>>{};

  final intervals = <LirValue, Interval>{};
  final _liveIn = <LirBlock, Set<LirValue>>{};
  final _liveAfter = <LirCall, Set<LirValue>>{};

  this {
    _solve();
    _recordCalls();
    _buildIntervals();
    for (final MapEntry(key: call, value: live) in _liveAfter.entries) {
      final isNative = call is Call && call.symbol == callNativeSymbol;
      for (final value in live) {
        intervals[value]!
          ..crossesCall = true
          ..crossesNative |= isNative;
      }
    }
    _relate();
    for (final block in order) {
      if (block.terminator case Invoke(:final onThrow)) {
        for (final value in [
          ..._kept(onThrow.arguments),
          ...?_liveIn[onThrow.target],
        ]) {
          intervals[value]!.crossesThrow = true;
        }
      }
    }
  }

  /// The values from earlier blocks that are used on paths from [block].
  Set<LirValue> liveIn(LirBlock block) => _liveIn[block]!;

  /// References that have to survive at least one call.
  Iterable<LirValue> get referencesAcrossCalls => [
    for (final interval in intervals.values)
      if (interval.crossesCall && interval.value.type == .ref) interval.value,
  ];

  /// The values that exist before [call] and are used after it.
  Set<LirValue> liveAfter(LirCall call) => _liveAfter[call]!;

  static List<LirBlock> _orderOf(LirFunction function) {
    Iterable<LirBlock> successors(LirBlock block) =>
        block.terminator!.edges.map((edge) => edge.target);
    final all = reversePostorder(function.entry, successors);
    // Blocks that only lead to throws, or that only throws lead to.
    final cold = <LirBlock>{};
    for (final block in all.reversed) {
      final next = successors(block);
      final isEnd = block.terminator is! Return && next.isEmpty;
      if (isEnd || next.isNotEmpty && next.every(cold.contains)) {
        cold.add(block);
      }
    }
    final usual = reversePostorder(
      function.entry,
      (block) => switch (block.terminator!) {
        Invoke(:final onReturn) => [onReturn.target],
        final end => end.edges.map((edge) => edge.target),
      },
    ).toSet();
    bool isLast(LirBlock block) =>
        block != function.entry &&
        (cold.contains(block) || !usual.contains(block));
    return [...all.where((block) => !isLast(block)), ...all.where(isLast)];
  }

  void _relate() {
    void relate(LirValue a, LirValue b) {
      (related[a] ??= []).add(b);
      (related[b] ??= []).add(a);
    }

    for (final block in order) {
      final end = block.terminator!;
      for (final edge in end.edges) {
        final parameters = edge.target.parameters;
        final implicit = parameters.length - edge.arguments.length;
        for (final (i, argument) in edge.arguments.indexed) {
          relate(parameters[implicit + i], argument);
        }
      }
    }
  }

  List<LirValue> _kept(Iterable<LirValue> values) => [
    for (final value in values)
      if (!selection.isFolded(value)) value,
  ];

  List<LirValue> _inputsOf(LirInstruction instruction) =>
      _kept(selection.inputsOf(instruction));

  /// What the end of [block] uses, after a call it makes.
  List<LirValue> _endUses(LirBlock block) => _kept([
    ...selection.endInputsOf(block.terminator!),
    for (final edge in block.terminator!.edges) ...edge.arguments,
  ]);

  /// The call that ends [block], if there is one.
  static LirCall? _endCall(LirBlock block) => switch (block.terminator) {
    Invoke(:final call) => call,
    _ => null,
  };

  Set<LirValue> _liveOut(LirBlock block) => {
    for (final edge in block.terminator!.edges) ...?_liveIn[edge.target],
  };

  /// Whether some block comes after one that it leads to, as in loops.
  bool _goesBack() {
    final seen = <LirBlock>{};
    for (final block in order) {
      seen.add(block);
      if (block.terminator!.edges.any((edge) => seen.contains(edge.target))) {
        return true;
      }
    }
    return false;
  }

  /// Grows live-in sets until stable; each is bounded by the value count.
  void _solve() {
    // Otherwise once is enough.
    final repeats = _goesBack();
    bool changed;
    do {
      changed = false;
      for (final block in order.reversed) {
        final live = _liveOut(block)..addAll(_endUses(block));
        if (_endCall(block) case final call?) live.addAll(_inputsOf(call));
        for (final instruction in block.instructions.reversed) {
          live.remove(instruction);
          if (!selection.isFolded(instruction)) {
            live.addAll(_inputsOf(instruction));
          }
        }
        live.removeAll(block.parameters);
        if (live.length != _liveIn[block]?.length) {
          _liveIn[block] = live;
          changed = repeats;
        }
      }
    } while (changed);
  }

  /// Finds what is alive at each call, now that live-in sets are stable.
  void _recordCalls() {
    for (final block in order) {
      final live = _liveOut(block)..addAll(_endUses(block));
      if (_endCall(block) case final call?) {
        _liveAfter[call] = Set.of(live);
        live.addAll(_inputsOf(call));
      }
      for (final instruction in block.instructions.reversed) {
        live.remove(instruction);
        if (instruction is LirCall) _liveAfter[instruction] = Set.of(live);
        if (!selection.isFolded(instruction)) {
          live.addAll(_inputsOf(instruction));
        }
      }
    }
  }

  /// How many loops each block is in. A loop runs from the target of an edge
  /// back in reverse postorder to its source.
  static Map<LirBlock, int> _depthsOf(LirFunction function) {
    final all = reversePostorder(
      function.entry,
      (block) => block.terminator!.edges.map((edge) => edge.target),
    );
    final numbers = {for (final (i, block) in all.indexed) block: i};
    final changes = List.filled(all.length + 1, 0);
    for (final (i, block) in all.indexed) {
      for (final edge in block.terminator!.edges) {
        final target = numbers[edge.target]!;
        if (target > i) continue;
        changes[target]++;
        changes[i + 1]--;
      }
    }
    var depth = 0;
    return {for (final (i, block) in all.indexed) block: depth += changes[i]};
  }

  int _blockNumber = 0;
  int _useWeight = 1;

  Interval _include(LirValue value, int position) =>
      (intervals[value] ??= Interval(value, position))
        ..extend(position, _blockNumber);

  /// Includes [value] where an instruction reads or writes it.
  void _use(LirValue value, int position) =>
      _include(value, position).weight += _useWeight;

  void _buildIntervals() {
    var position = 0;
    for (final (number, block) in order.indexed) {
      _blockNumber = number;
      // Each loop around a use makes it count eight times as much.
      _useWeight = 1 << 3 * min(_depths[block]!, 6);
      for (final value in [
        ..._liveIn[block]!,
        ...block.parameters.where(selection.isUsed),
      ]) {
        _include(value, position);
      }
      for (final instruction in block.instructions) {
        position += 2;
        if (selection.isFolded(instruction)) continue;
        for (final input in _inputsOf(instruction)) {
          _use(input, position);
        }
        if (selection.isUsed(instruction)) _use(instruction, position + 1);
      }
      position += 2;
      if (_endCall(block) case final call?) {
        for (final input in _inputsOf(call)) {
          _use(input, position);
        }
        position += 2;
      }
      for (final value in _endUses(block)) {
        _use(value, position);
      }
      for (final value in _liveOut(block)) {
        _include(value, position);
      }
      position += 2;
    }
  }
}
