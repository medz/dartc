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
  final stepEdge = ascending ? test.yes : test.no;
  final exitEdge = ascending ? test.no : test.yes;
  final blocks = {for (final block in body.blocks) block.id: block};
  final step = blocks[stepEdge.block]!;
  final terms = header.definitions.take(header.definitions.length - 1).toList();
  final ValueId accumulator;
  final List<ValueId> next;
  if (tail) {
    final exit = blocks[exitEdge.block]!;
    if (step.parameters.isNotEmpty || !_tailExit(exit, exitEdge, sum)) {
      return null;
    }
    if (step.definitions.lastOrNull
        case (_, StaticCall(:final target, :final arguments))
        when target == body.declaration) {
      accumulator = sum;
      terms.addAll(step.definitions.take(step.definitions.length - 1));
      next = arguments;
    } else {
      return null;
    }
  } else {
    if (!_isSumEntry(entry) ||
        stepEdge.arguments.singleOrNull != sum ||
        exitEdge.arguments.singleOrNull != sum ||
        !_returnsSum(blocks, exitEdge)) {
      return null;
    }
    final end = step.end;
    if (end is! Jump || end.edge.block != header.id) return null;
    accumulator = step.parameters.single;
    terms.addAll(step.definitions);
    next = end.edge.arguments;
  }
  final value = next[1 - counter];
  if (!_independentTerm(terms, index, accumulator, value, work)) return null;
  return _rangeLoop(
    name,
    body.valueLimit,
    (index, accumulator),
    terms,
    (next[counter], value),
    test.condition,
    compare is WordEquals,
  );
}

bool _tailExit(BasicBlock<MirOp> exit, Edge edge, ValueId sum) {
  final end = exit.end;
  if (exit.definitions.isNotEmpty || end is! Return) return false;
  return edge.arguments.isEmpty
      ? end.value == sum
      : edge.arguments.singleOrNull == sum &&
            exit.parameters.single == end.value;
}

/// Enter at the test, then fall through from the term to the next test.
/// Both forms use the same loop with one branch per iteration.
MirFunction _rangeLoop(
  Declaration name,
  int first,
  (ValueId, ValueId) inputs,
  List<(ValueId, MirOp)> terms,
  (ValueId, ValueId) next,
  ValueId condition,
  bool equal,
) {
  final low = ValueId(first),
      high = ValueId(first + 1),
      zero = ValueId(first + 2);
  final cursor = ValueId(first + 3), partial = ValueId(first + 4);
  const entry = BlockId(0),
      body = BlockId(1),
      test = BlockId(2),
      done = BlockId(3);
  final step = Edge(body, [cursor, partial]), exit = Edge(done);
  return MirFunction(name, [
    BasicBlock(
      entry,
      [high, low],
      [(zero, IntLiteral(0))],
      Jump(Edge(test, [high, zero])),
    ),
    BasicBlock(
      body,
      [inputs.$1, inputs.$2],
      terms,
      Jump(Edge(test, [next.$1, next.$2])),
    ),
    BasicBlock(
      test,
      [cursor, partial],
      [(condition, equal ? WordEquals(cursor, low) : IntLess(low, cursor))],
      equal ? Branch(condition, exit, step) : Branch(condition, step, exit),
    ),
    BasicBlock(done, [], [], Return(partial)),
  ]);
}

bool _isSumEntry(BasicBlock<MirOp> entry) {
  if (entry.definitions.singleOrNull case (final zero, IntLiteral(value: 0))) {
    final seed = (entry.end as Jump).edge.arguments;
    return seed[0] == entry.parameters.single && seed[1] == zero;
  }
  return false;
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
