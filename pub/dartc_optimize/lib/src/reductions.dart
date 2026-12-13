part of '../dartc_optimize.dart';

/// Specialize the sum loop produced by [accumulateSums] to (low, high].
/// Its term depends only on the index. The only other carried word is
/// the sum, used once in an addition. A wrapped sum has zero as identity.
MirFunction? sumRange(MirFunction body, Declaration name) {
  if (body.parameters.length != 1 ||
      body.blocks.length < 4 ||
      body.signature.returnsDouble ||
      body.signature.doubles.isNotEmpty ||
      _countdown(body) != 0) {
    return null;
  }
  final entry = body.blocks.first, header = body.blocks[1];
  if (entry.definitions.singleOrNull case (final zero, IntLiteral(value: 0))
      when entry.end is Jump &&
          header.parameters.length == 2 &&
          header.end is Branch) {
    final seed = (entry.end as Jump).edge.arguments;
    if (seed[0] != entry.parameters.single || seed[1] != zero) return null;
    final [index, sum] = header.parameters;
    final test = header.end as Branch;
    if (header.definitions.lastOrNull?.$1 != test.condition ||
        !header.definitions.every((d) => _arithmetic(d.$2))) {
      return null;
    }
    final compare = header.definitions.last.$2;
    final bool ascendingTest;
    if (compare is IntLess) {
      ascendingTest = compare.right == index;
    } else if (compare is WordEquals) {
      ascendingTest = false;
    } else {
      return null;
    }
    final step = ascendingTest ? test.yes : test.no;
    final exit = ascendingTest ? test.no : test.yes;
    final blocks = {for (final block in body.blocks) block.id: block};
    if (step.arguments.singleOrNull != sum ||
        exit.arguments.singleOrNull != sum ||
        !_independentTerm(blocks[step.block]!, header.id, index) ||
        !_returnsSum(blocks, exit)) {
      return null;
    }
    final low = ValueId(body.valueLimit);
    final bound = compare is WordEquals
        ? WordEquals(index, low)
        : IntLess(low, index);
    return MirFunction(name, [
      BasicBlock(
        entry.id,
        [...entry.parameters, low],
        entry.definitions,
        entry.end,
      ),
      BasicBlock(header.id, header.parameters, [
        ...header.definitions.take(header.definitions.length - 1),
        (test.condition, bound),
      ], compare is WordEquals ? test : Branch(test.condition, step, exit)),
      ...body.blocks.skip(2),
    ]);
  }
  return null;
}

bool _independentTerm(BasicBlock<MirOp> step, BlockId header, ValueId index) {
  if (step.end case Jump(edge: Edge(:final block, :final arguments))
      when block == header && arguments.length == 2) {
    final known = {index};
    for (final (id, op) in step.definitions) {
      if (id == arguments.last) {
        if (op is! IntAdd ||
            op.left != step.parameters.single ||
            !known.contains(op.right)) {
          return false;
        }
      } else {
        if (!_arithmetic(op) || !mirInputs(op).every(known.contains)) {
          return false;
        }
        known.add(id);
      }
    }
    return step.definitions.lastOrNull?.$1 == arguments.last &&
        known.contains(arguments.first);
  }
  return false;
}

/// Follow the nonrecursive arm, including the join of a conditional.
/// Only zero and the unmodified accumulator can reach the return.
bool _returnsSum(Map<BlockId, BasicBlock<MirOp>> blocks, Edge edge) {
  final values = {edge.arguments.single: 1};
  while (true) {
    final block = blocks[edge.block]!;
    for (final (i, parameter) in block.parameters.indexed) {
      final value = values[edge.arguments[i]];
      if (value == null) return false;
      values[parameter] = value;
    }
    for (final (id, op) in block.definitions) {
      switch (op) {
        case IntLiteral(value: 0):
          values[id] = 0;
        case IntAdd(:final left, :final right):
          final a = values[left], b = values[right];
          if (a == null || b == null || a + b > 1) return false;
          values[id] = a + b;
        default:
          return false;
      }
    }
    switch (block.end) {
      case Return(:final value):
        return values[value] == 1;
      case Jump(edge: final next):
        edge = next; // _countdown established a forward path.
      case Branch():
        return false;
    }
  }
}
