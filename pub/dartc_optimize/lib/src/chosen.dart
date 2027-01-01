part of '../dartc_optimize.dart';

extension ChosenCalls on LeafInliner {
  /// Inlines what can be since [function] was optimized. A call whose callee
  /// only chooses by the class of an argument becomes the call it chooses
  /// where that class is known, and is then like any other. [inlined] is as
  /// for [inlineLocals].
  MirFunction inlineAgain(
    MirFunction function,
    Set<Declaration> inlined, {
    required int maxValues,
  }) {
    if (_divided(function, maxValues) case final divided?) {
      _replace(divided);
      return inline(divided, maxValues: maxValues);
    }
    if (!function.has(.call)) return function;
    final chosen = <ValueId, StaticCall>{};
    for (final block in function.blocks) {
      if (!block.has(.call)) continue;
      for (final (id, op) in block.definitions) {
        if (op is! StaticCall) continue;
        final call = _chosen(op, function.operations);
        // A cycle of calls could come back to the same choice for ever.
        if (call != null &&
            _choices.add((function.declaration, op.target, call.target))) {
          chosen[id] = call;
        }
      }
    }
    if (chosen.isEmpty) {
      return inlineLocals(function, inlined, maxValues: maxValues);
    }
    final direct = function.withBlocks([
      for (final b in function.blocks)
        b.replacing((id, op) => chosen[id] ?? op),
    ]);
    _replace(direct);
    return inline(direct, maxValues: maxValues);
  }

  /// The only call that [call] leads to, if that is all it does with the
  /// arguments whose class [ops] tell.
  StaticCall? _chosen(StaticCall call, ValueTable<MirOp> ops) {
    final body = bodyOf(call.target);
    if (body == null || !body.blocks.first.definitions.every(_onlyAsks)) {
      return null;
    }
    final arguments = _given(body, call.arguments);
    final words = <ValueId, int>{}, names = <ValueId, ValueId>{};
    final passed = <BlockId>{};
    (ValueId, StaticCall)? found;
    var block = body.blocks.first;
    while (passed.add(block.id)) {
      for (final (id, op) in block.definitions) {
        if (op is StaticCall && found == null) {
          found = (id, op);
          continue;
        }
        final word = switch (op) {
          IntLiteral(:final value) => value,
          ClassTag(:final receiver) => _classIn(ops[arguments[receiver]]),
          BinaryWord(:final left, :final right) => switch ((
            words[left],
            words[right],
          )) {
            (final a?, final b?) => _Numbers._computed(op, a, b),
            _ => null,
          },
          _ => null,
        };
        if (word == null) return null;
        words[id] = word;
      }
      final Edge way;
      switch (block.end) {
        case Return(:final value):
          final (id, inner) = found ?? (null, null);
          if (id != (names[value] ?? value)) return null;
          final given = [for (final v in inner!.arguments) ?arguments[v]];
          if (given.length != inner.arguments.length) return null;
          // The call stands for a body that takes the place of [call].
          return StaticCall(
            inner.target,
            given,
            signature: inner.signature,
            line: inner.line,
          ).movedInto(body.declaration, call, (v) => v) as StaticCall;
        case Branch(:final condition, :final yes, :final no):
          final word = words[condition];
          if (word == null) return null;
          way = word != 0 ? yes : no;
        case Jump(:final edge):
          way = edge;
        case Catch() || Stop() || Unreachable():
          return null;
      }
      block = body.blockTable[way.block]!;
      for (final (i, p) in block.parameters.indexed) {
        final v = way.arguments[i];
        names[p] = names[v] ?? v;
      }
    }
    return null;
  }

  static bool _onlyAsks((ValueId, MirOp) definition) => switch (definition.$2) {
    StaticCall() || IntLiteral() || ClassTag() || BinaryWord() => true,
    _ => false,
  };

  static int? _classIn(MirOp? op) => switch (op) {
    NewInstance(:final classTag) || StaticCall(:final classTag) => classTag,
    _ => null,
  };
}
