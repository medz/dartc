part of '../mir.dart';

extension MirReferences on MirFunction {
  /// The values that can be objects of the heap, whose addresses the
  /// collector has to find.
  Set<ValueId> get references {
    final found = {
      for (final i in signature.references) parameters[i],
      for (final block in blocks)
        for (final (id, op) in block.definitions)
          if (_isReference(op, operations)) id,
    };
    for (var size = 0; size != found.length;) {
      size = found.length;
      for (final block in blocks) {
        for (final (id, op) in block.definitions) {
          if (op case ProjectRecord(:final record, :final index)) {
            if (operations[record] case ConstructRecord(:final fields)
                when found.contains(fields[index])) {
              found.add(id);
            }
          }
        }
        for (final edge in block.end.edges) {
          for (final (i, value) in edge.arguments.indexed) {
            if (found.contains(value)) {
              found.add(blockTable[edge.block]!.parameters[i]);
            }
          }
        }
      }
    }
    return found;
  }
}

bool _isReference(MirOp op, ValueTable<MirOp> definitions) => switch (op) {
  StaticCall(:final signature) ||
  Invoke(:final signature) => signature.returnsReference,
  CaughtObject() || Activate() || Suspend() || CloneInstance() => true,
  NewInstance(:final storage) => storage != .frame,
  ReadField(:final reference) || ReadElement(:final reference) => reference,
  ReadBinding(:final word) => word.traced,
  ProjectRecord(:final record, :final index) => switch (definitions[record]) {
    StaticCall(:final signature) ||
    Invoke(:final signature) => signature.resultLanes[index].traced,
    _ => false,
  },
  ToGeneral() || FinishText() => true,
  _ => op.effects.allocates.isNotEmpty,
};
