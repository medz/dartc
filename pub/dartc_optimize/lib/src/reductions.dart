part of '../dartc_optimize.dart';

/// Specialize a counted sum to (low, high]. [accumulateSums] introduces
/// an accumulator for a returned sum. A tail recursion may already take
/// one as an argument. Either way, each range begins with zero.
/// [work] supplies the closed scalar callees that a term may use.
MirFunction? sumRange(
  MirFunction body,
  Declaration name, {
  Map<Declaration, ScalarWork> work = const {},
}) {
  if (body.signature.returnsDouble || body.signature.doubles.isNotEmpty) {
    return null;
  }
  final counter = _countdown(body);
  if (counter == null) return null;
  final entry = body.blocks.first;
  final tail = entry.end is Branch;
  final header = tail ? entry : body.blocks[1];
  if (header.parameters.length != 2) return null;
  if (!tail && body.parameters.length != 1) return null;
  final index = header.parameters[counter],
      sum = header.parameters[1 - counter];
  // _countdown established the comparison and unit step.
  final test = header.end as Branch;
  if (header.definitions.lastOrNull?.$1 != test.condition ||
      !header.definitions.every((d) => _arithmetic(d.$2))) {
    return null;
  }
  final compare = header.definitions.last.$2;
  final ascending = compare is IntLess && compare.right == index;
  final step = ascending ? test.yes : test.no;
  final exit = ascending ? test.no : test.yes;
  final blocks = {for (final block in body.blocks) block.id: block};
  final low = ValueId(body.valueLimit);
  final bound = compare is WordEquals
      ? WordEquals(index, low)
      : IntLess(low, index);
  final loop = BasicBlock<MirOp>(header.id, header.parameters, [
    ...header.definitions.take(header.definitions.length - 1),
    (test.condition, bound),
  ], compare is WordEquals ? test : Branch(test.condition, step, exit));
  if (tail) {
    return _tailRange(
      body,
      name,
      work,
      loop,
      low,
      counter,
      blocks[step.block]!,
      blocks[exit.block]!,
      exit.arguments,
    );
  }
  if (!_isSumEntry(entry)) return null;
  final next = blocks[step.block]!;
  if (step.arguments.singleOrNull != sum ||
      exit.arguments.singleOrNull != sum ||
      next.end is! Jump ||
      !_returnsSum(blocks, exit)) {
    return null;
  }
  final jump = (next.end as Jump).edge;
  if (jump.block != header.id ||
      !_independentTerm(
        next.definitions,
        index,
        next.parameters.single,
        jump.arguments.last,
        work,
      )) {
    return null;
  }
  final inputs = [...entry.parameters, low];
  return MirFunction(name, [
    BasicBlock(entry.id, inputs, entry.definitions, entry.end),
    loop,
    ...body.blocks.skip(2),
  ]);
}

bool _isSumEntry(BasicBlock<MirOp> entry) {
  if (entry.definitions.singleOrNull case (final zero, IntLiteral(value: 0))) {
    final seed = (entry.end as Jump).edge.arguments;
    return seed[0] == entry.parameters.single && seed[1] == zero;
  }
  return false;
}

/// Replace the terminal self-call with a jump. Nothing other than the
/// accumulator may cross the exit edge.
MirFunction? _tailRange(
  MirFunction body,
  Declaration name,
  Map<Declaration, ScalarWork> work,
  BasicBlock<MirOp> header,
  ValueId low,
  int counter,
  BasicBlock<MirOp> step,
  BasicBlock<MirOp> exit,
  List<ValueId> exitArgs,
) {
  final index = header.parameters[counter],
      sum = header.parameters[1 - counter];
  if (step.parameters.isNotEmpty ||
      exit.definitions.isNotEmpty ||
      exit.end is! Return) {
    return null;
  }
  final result = (exit.end as Return).value;
  if (exitArgs.isEmpty
      ? result != sum
      : exitArgs.singleOrNull != sum || exit.parameters.single != result) {
    return null;
  }
  if (step.definitions.lastOrNull
      case (_, StaticCall(:final target, :final arguments))
      when target == body.declaration) {
    final terms = step.definitions.take(step.definitions.length - 1).toList();
    if (!_independentTerm(terms, index, sum, arguments[1 - counter], work)) {
      return null;
    }
    final high = ValueId(body.valueLimit + 1),
        zero = ValueId(body.valueLimit + 2);
    final entry = BlockId(
      body.blocks.map((b) => b.id.index).reduce((a, b) => a > b ? a : b) + 1,
    );
    return MirFunction(name, [
      BasicBlock(
        entry,
        [high, low],
        [(zero, IntLiteral(0))],
        Jump(Edge(header.id, counter == 0 ? [high, zero] : [zero, high])),
      ),
      header,
      BasicBlock(step.id, [], terms, Jump(Edge(header.id, arguments))),
      exit,
    ]);
  }
  return null;
}

bool _independentTerm(
  List<(ValueId, MirOp)> terms,
  ValueId index,
  ValueId sum,
  ValueId next,
  Map<Declaration, ScalarWork> work,
) {
  final known = {index};
  var found = false;
  for (final (id, op) in terms) {
    if (id == next) {
      if (op is! IntAdd) return false;
      found =
          op.left == sum && known.contains(op.right) ||
          op.right == sum && known.contains(op.left);
    } else {
      final pure =
          _arithmetic(op) || op is StaticCall && work.containsKey(op.target);
      if (!pure || !mirInputs(op).every(known.contains)) return false;
      known.add(id);
    }
  }
  return found;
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
