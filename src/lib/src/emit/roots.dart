import 'package:dartc_compiler/lir.dart';

/// References that need no heap tracing, even when passed along an edge.
Set<LirValue> nonHeapRoots(
  LirFunction function,
  Iterable<LirValue> roots,
  Map<String, int> isolated,
) {
  bool odd(LirValue value) => value is ConstInt && value.value.isOdd;
  bool permanent(LirValue value) => switch (value) {
    ConstNull() => true,
    // Shared static objects are immutable and refer only to each other.
    StaticObject(:final symbol) => !isolated.containsKey(symbol),
    Convert(op: .intToRef, operand: ConstInt(:final value)) =>
      value == 0 || value.isOdd,
    Convert(
      op: .intToRef,
      operand: IntBinary(op: .or, :final left, :final right),
    ) =>
      odd(left) || odd(right),
    _ => false,
  };
  final known = roots.where(permanent).toSet();
  if (!roots.any((value) => value is LirParameter)) {
    return known;
  }

  final unproven = <LirParameter, int>{};
  final users = <LirValue, List<LirParameter>>{};
  for (final block in function.blocks) {
    final end = block.terminator!;
    for (final edge in end.edges) {
      if (edge.target == function.entry) continue;
      final implicit = end.implicit(edge).length;
      for (final (i, parameter) in edge.target.parameters.indexed) {
        if (parameter.type != .ref) continue;
        unproven.update(parameter, (count) => count + 1, ifAbsent: () => 1);
        if (i >= implicit) {
          final value = edge.arguments[i - implicit];
          if (value is LirParameter || permanent(value)) {
            (users[value] ??= []).add(parameter);
            if (value is! LirParameter) known.add(value);
          }
        }
      }
    }
  }

  final pending = known.toList();
  while (pending.isNotEmpty) {
    final parameters = users[pending.removeLast()];
    if (parameters == null) continue;
    for (final parameter in parameters) {
      final left = unproven[parameter]! - 1;
      unproven[parameter] = left;
      if (left == 0 && known.add(parameter)) pending.add(parameter);
    }
  }
  return known;
}
