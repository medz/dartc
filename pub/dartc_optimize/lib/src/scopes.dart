part of '../dartc_optimize.dart';

/// The owner consults the keep-alive count after main returns. A local
/// handle closed in its opening block cannot contribute to that count.
/// Its code address and the thread check remain observable in C.
Map<Declaration, MirFunction> scopeCallbacks(
  Declaration root,
  Map<Declaration, MirFunction> bodies,
) {
  final main = bodies[root]!;
  if (!main.callees.contains(openCallback)) return bodies;
  for (final body in bodies.values) {
    for (final id in body.callees) {
      if (id == postCallback ||
          id == callbackContext ||
          id == keepCallbackAlive ||
          id == callbackKeepsAlive ||
          body != main && (id == openCallback || id == closeCallback)) {
        return bodies;
      }
    }
  }
  final ops = main.indexDefinitions();
  final blocks = <BasicBlock<MirOp>>[];
  for (final b in main.blocks) {
    final open = <int>{};
    final definitions = <(ValueId, MirOp)>[];
    for (final (id, op) in b.definitions) {
      if (op is! StaticCall ||
          op.target != openCallback && op.target != closeCallback) {
        definitions.add((id, op));
        continue;
      }
      final slot = ops[op.arguments.first];
      if (slot is! IntLiteral) return bodies;
      if (op.target == openCallback) {
        if (ops[op.arguments.last] is! NullLiteral || !open.add(slot.value)) {
          return bodies;
        }
      } else {
        open.remove(slot.value);
      }
      definitions.add((id, NullLiteral()));
    }
    if (open.isNotEmpty) return bodies;
    blocks.add(
      BasicBlock(b.id, b.parameters, definitions, b.end, cold: b.cold),
    );
  }
  return {...bodies, root: main.withBlocks(pruneScalars(blocks))};
}
