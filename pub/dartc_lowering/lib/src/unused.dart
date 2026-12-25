import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';

/// Drops the values that nothing uses.
List<BasicBlock<WordOp>> withoutUnused(List<BasicBlock<WordOp>> blocks) {
  final uses = <ValueId, int>{}, pure = <ValueId, WordOp>{};
  for (final b in blocks) {
    for (final (id, op) in b.definitions) {
      if (op.effects.result != .none && op.effects.writes.isEmpty) {
        pure[id] = op;
      }
      for (final v in op.inputs) {
        uses[v] = (uses[v] ?? 0) + 1;
      }
    }
    for (final v in b.end.inputs) {
      uses[v] = (uses[v] ?? 0) + 1;
    }
  }
  final pending = [...pure.keys.where((id) => !uses.containsKey(id))];
  final unused = {...pending};
  while (pending.isNotEmpty) {
    for (final v in pure[pending.removeLast()]!.inputs) {
      final left = uses[v] = uses[v]! - 1;
      if (left == 0 && pure.containsKey(v)) {
        unused.add(v);
        pending.add(v);
      }
    }
  }
  return [
    for (final b in blocks)
      b.changed(
        definitions: b.definitions.where((d) => !unused.contains(d.$1)),
      ),
  ];
}
