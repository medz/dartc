part of '../dartc_optimize.dart';

/// Takes the last calls out of functions that need a frame for nothing else.
extension on LeafInliner {
  /// [body] with the bodies of its calls, if these are guarded and take no
  /// more room than the calls. A call that ends the function needs no frame, so
  /// it may stay.
  MirFunction? _withoutFrame(_Leaf body, int maxValues) {
    final small = {
      for (final (id, op) in body.calling)
        if (op is StaticCall)
          if (_guarded(op.target) case final callee?
              when callee.guarded && callee.small)
            id: callee.body,
    };
    if (small.isEmpty) return null;
    final whole = _endingWithCalls(body.body);
    final leaf = identical(whole, body.body) ? body : _Leaf(whole);
    if (!leaf.straight) return null;
    if (leaf.calling.any(
      (d) => !small.containsKey(d.$1) && !leaf.last.contains(d.$1),
    )) {
      return null;
    }
    final values = small.values.fold(
      whole.valueLimit,
      (sum, body) => sum + body.valueLimit,
    );
    return values > maxValues ||
            whole.blocks.any((b) => small.keys.any(b.catches))
        ? null
        : _moveBodies(whole, small);
  }

  /// [function] with the result of a call that always gives null, as one of a
  /// `void` function does, in place of the null that it returns after that.
  MirFunction _endingWithCalls(MirFunction function) {
    if (!_nullResult(function.signature)) return function;
    final blocks = [...function.blocks];
    late final ops = function.operations;
    var changes = false;
    for (final (i, b) in blocks.indexed) {
      if (!b.names) continue;
      final at = b.definitions.lastIndexWhere((d) => d.$2 is! NullLiteral);
      if (at < 0) continue;
      if (b.definitions[at] case (final call, StaticCall(:final target))
          when _nulls.contains(target) &&
              !b.catches(call) &&
              ops[function.returned(b.end)] is NullLiteral) {
        blocks[i] = b.changed(
          definitions: b.definitions.sublist(0, at + 1),
          end: Return(call),
        );
        changes = true;
      }
    }
    return changes ? function.withBlocks(_reachable(blocks)) : function;
  }

  /// Whether [body] returns nothing but null.
  bool _givesNull(MirFunction body) {
    final ops = body.operations;
    return _nullResult(body.signature) &&
        body.blocks.every(
          (b) => switch (b.end) {
            Return(:final value) => switch (ops[value]) {
              NullLiteral() => true,
              StaticCall(:final target, :final fails) =>
                fails || _nulls.contains(target),
              _ => false,
            },
            _ => true,
          },
        );
  }

  static bool _nullResult(CallSignature signature) =>
      signature.returnsReference && !signature.returnsLanes;
}

extension on MirFunction {
  /// What [end] returns, maybe by a block that only does that.
  ValueId? returned(Transfer end) {
    if (end case Return(:final value)) return value;
    if (end case Jump(:final edge)) {
      final BasicBlock(:parameters, :definitions, end: next) =
          blockTable[edge.block]!;
      if (next case Return(:final value)
          when definitions.every((d) => d.$2 is NullLiteral)) {
        final index = parameters.indexOf(value);
        return index < 0 ? value : edge.arguments[index];
      }
    }
    return null;
  }
}
