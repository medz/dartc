part of '../dartc_optimize.dart';

extension LocalObjects on LeafInliner {
  /// Puts into [function] what makes an object and what uses it, if only that
  /// keeps the object from being its fields. The bodies take the place of the
  /// calls and of the allocation.
  MirFunction _inlineLocals(MirFunction function, int maxValues) {
    final makers = <ValueId, _Leaf>{};
    final users = <ValueId, Map<ValueId, _Leaf>>{};
    void drop(ValueId id) {
      makers.remove(id);
      users.remove(id);
    }

    for (final block in function.blocks) {
      for (final (id, op) in block.definitions) {
        if (op is NewInstance) users[id] = {};
        if (op is! StaticCall || block.catches(id)) continue;
        if (_leaf(op.target) case final maker? when maker.makes) {
          makers[id] = maker;
          users[id] = {};
        }
      }
    }
    if (users.isEmpty) return function;
    for (final block in function.blocks) {
      for (final (id, op) in block.definitions) {
        switch (op) {
          case ReadField() || IsNull():
            break;
          case WriteField(:final value):
            drop(value);
          case StaticCall(:final target, :final arguments)
              when !block.catches(id):
            for (final (i, argument) in arguments.indexed) {
              final uses = users[argument];
              if (uses == null) continue;
              final callee = _leaf(target);
              callee != null && callee.uses(i)
                  ? uses[id] = callee
                  : drop(argument);
            }
          default:
            op.inputs.forEach(drop);
        }
      }
      block.end.inputs.forEach(drop);
    }
    final bodies = <ValueId, MirFunction>{};
    var values = function.valueLimit;
    for (final MapEntry(key: id, value: uses) in users.entries) {
      final needed = {...uses, id: ?makers[id]};
      final size = needed.values.fold(0, (n, leaf) => n + leaf.body.valueLimit);
      if (values + size > maxValues) continue;
      values += size;
      bodies.addAll({for (final e in needed.entries) e.key: e.value.body});
    }
    return bodies.isEmpty ? function : _moveBodies(function, bodies);
  }
}
