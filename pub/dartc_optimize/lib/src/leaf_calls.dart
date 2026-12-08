part of '../dartc_optimize.dart';

/// Inlines calls using the original MIR bodies available during library optimization.
final class LeafInliner(final Map<Declaration, MirFunction> _bodies) {
  final _leaves = <Declaration, _Leaf?>{};

  _Leaf? _leaf(Declaration target) => _leaves.putIfAbsent(target, () {
    final body = _bodies[target];
    return body != null && body.callees.isEmpty ? _Leaf(body.optimize()) : null;
  });

  /// Substitutes returned parameters and small, directly returned leaf bodies.
  /// Only calls in the original function are visited.
  MirFunction inline(MirFunction function, {required int maxValues}) {
    final aliases = <int, int>{};
    final tails = <int, MirFunction>{};
    var nextValue = function.valueLimit;
    for (final block in function.blocks) {
      // A removed ordinary call saves its argument bindings, call and return.
      var saved = 0;
      for (final (id, op) in block.definitions) {
        if (op is! StaticCall ||
            op.target.library != function.declaration.library) {
          continue;
        }
        final callee = _leaf(op.target);
        if (callee == null) continue;
        if (callee.parameter case final index?) {
          aliases[id] = op.arguments[index];
          saved += 2 + op.arguments.length;
        } else if (block.end case Return(:final value)
            when value == id &&
                block.definitions.last.$1 == id &&
                callee.cost <= saved + _tailCost(op, function.parameters) &&
                nextValue + callee.body.valueLimit <= maxValues) {
          tails[id] = callee.body;
          nextValue += callee.body.valueLimit;
        }
      }
    }
    if (aliases.isEmpty && tails.isEmpty) return function;
    return _substitute(function, aliases, tails);
  }
}

MirFunction _substitute(
  MirFunction function,
  Map<int, int> aliases,
  Map<int, MirFunction> tails,
) {
  int use(int value) {
    for (var parent = aliases[value]; parent != null; parent = aliases[value]) {
      final next = aliases[parent] ?? parent;
      aliases[value] = next;
      value = next;
    }
    return value;
  }

  final blocks = <BasicBlock<MirOp>>[];
  var nextBlock = function.blocks.fold(
    0,
    (limit, b) => b.id < limit ? limit : b.id + 1,
  );
  var offset = function.valueLimit;
  for (final block in function.blocks) {
    final definitions = [
      for (final (id, op) in block.definitions)
        if (!aliases.containsKey(id) && !tails.containsKey(id))
          (id, _operands(op, use)),
    ];
    final tail = tails[block.definitions.lastOrNull?.$1];
    if (tail == null) {
      blocks.add(
        BasicBlock(
          block.id,
          block.parameters,
          definitions,
          _transfer(block.end, use, (id) => id),
        ),
      );
      continue;
    }
    final call = block.definitions.last.$2 as StaticCall;
    final ids = {for (final b in tail.blocks) b.id: nextBlock++};
    int value(int id) => offset + id;
    blocks.add(
      BasicBlock(
        block.id,
        block.parameters,
        definitions,
        Jump(Edge(ids[tail.blocks.first.id]!, call.arguments.map(use))),
      ),
    );
    for (final b in tail.blocks) {
      blocks.add(
        BasicBlock(ids[b.id]!, b.parameters.map(value), [
          for (final (id, op) in b.definitions)
            (value(id), _operands(op, value)),
        ], _transfer(b.end, value, (id) => ids[id]!)),
      );
    }
    offset += tail.valueLimit;
  }
  return MirFunction(function.declaration, blocks);
}

final class _Leaf(final MirFunction body) {
  late final int? parameter = switch (body.blocks) {
    [BasicBlock(definitions: [], end: Return(:final value))] =>
      body.parameters.indexOf(value),
    _ => null,
  };

  // Each definition and each control transfer contributes one unit of MIR.
  late final cost = body.blocks.fold(
    0,
    (sum, b) => sum + b.definitions.length + 1,
  );
}

/// One tail transfer plus arguments that differ from their incoming slots.
int _tailCost(StaticCall call, List<int> parameters) =>
    1 +
    call.arguments.indexed
        .where((arg) => arg.$2 != parameters.elementAtOrNull(arg.$1))
        .length;

MirOp _operands(MirOp op, int Function(int) value) => switch (op) {
  IntLiteral() ||
  NullLiteral() ||
  StringLiteral() ||
  FunctionReference() ||
  ReadBinding() => op,
  WriteBinding(:final word, value: final id) => WriteBinding(word, value(id)),
  IntToString(value: final arg) => IntToString(value(arg)),
  IsNull(value: final arg) => IsNull(value(arg)),
  Invoke(:final function, :final arguments) => Invoke(
    value(function),
    arguments.map(value).toList(),
  ),
  IntAdd(:final left, :final right) => IntAdd(value(left), value(right)),
  IntSubtract(:final left, :final right) => IntSubtract(
    value(left),
    value(right),
  ),
  IntLess(:final left, :final right) => IntLess(value(left), value(right)),
  ListLength(:final list) => ListLength(value(list)),
  StaticCall(:final target, :final arguments) => StaticCall(
    target,
    arguments.map(value),
  ),
};

Transfer _transfer(
  Transfer end,
  int Function(int) value,
  int Function(int) block,
) {
  Edge edge(Edge e) => Edge(block(e.block), e.arguments.map(value));
  return switch (end) {
    Return(value: final id) => Return(value(id)),
    Jump(edge: final e) => Jump(edge(e)),
    Branch(:final condition, :final yes, :final no) => Branch(
      value(condition),
      edge(yes),
      edge(no),
    ),
  };
}
