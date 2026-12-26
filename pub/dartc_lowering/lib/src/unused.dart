import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';

/// Drops the values that nothing uses. The numbers of all are below [limit].
List<BasicBlock<WordOp>> withoutUnused(
  List<BasicBlock<WordOp>> blocks,
  int limit,
) {
  final uses = Int32List(limit), pure = ValueTable<WordOp>(limit);
  for (final b in blocks) {
    for (final (id, op) in b.definitions) {
      if (op.effects.result != .none && op.effects.writes.isEmpty) {
        pure[id] = op;
      }
      for (final v in op.inputs) {
        uses[v.index]++;
      }
    }
    for (final v in b.end.inputs) {
      uses[v.index]++;
    }
  }
  final pending = [
    for (final id in pure.keys)
      if (uses[id.index] == 0) id,
  ];
  if (pending.isEmpty) return blocks;
  final unused = ValueSet(limit)..addAll(pending);
  while (pending.isNotEmpty) {
    for (final v in pure[pending.removeLast()]!.inputs) {
      if (--uses[v.index] == 0 && pure.containsKey(v)) {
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
