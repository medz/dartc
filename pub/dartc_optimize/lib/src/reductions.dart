part of '../dartc_optimize.dart';

/// A range body receives the bounds and, if needed, the address of its
/// invariant arguments. The caller keeps the initial accumulator.
typedef SumRange = ({MirFunction body, int? seed});

/// Two limits, zero, two loop parameters and an optional argument base.
const sumRangeValues = 6;

/// Specialize a counted sum to (low, high]. [_accumulateSums] introduces
/// an accumulator for a returned sum. A tail recursion may already take
/// one as an argument. Either way, each range begins with zero.
/// [work] supplies the closed scalar callees that a term may use.
SumRange? sumRange(
  MirFunction body,
  Declaration name, {
  Map<Declaration, ScalarWork> work = const {},
}) {
  final sum = _sum(body, work);
  return sum == null ? null : (body: sum.range(name), seed: sum.seed);
}

// Recognize the recurrence once. A use of the last term needs no range loop.
typedef _Sum = ({
  int? seed,
  (int, int)? term,
  MirFunction Function(Declaration) range,
});

_Sum? _sum(MirFunction body, Map<Declaration, ScalarWork> work) {
  if (body.signature.returnsDouble || body.signature.doubles.isNotEmpty) {
    return null;
  }
  final counter = _countedWork(body, const {}, allowIncreasing: false)?.counter;
  if (counter == null) return null;
  final entry = body.blocks.first;
  final tail = entry.end is Branch;
  final header = tail ? entry : body.blocks[1];
  if (!tail && !_isSumEntry(entry)) return null;
  final index = header.parameters[counter];
  // _countdown established the comparison and unit step.
  final test = header.end as Branch;
  if (header.definitions.lastOrNull?.$1 != test.condition ||
      !header.definitions.every((d) => d.$2 is ScalarOp)) {
    return null;
  }
  final compare = header.definitions.last.$2;
  final ascending = compare is IntLess && compare.right == index;
  final stepEdge = ascending ? test.yes : test.no;
  final exitEdge = ascending ? test.no : test.yes;
  final blocks = body.blockTable;
  final step = blocks[stepEdge.block]!;
  final terms = header.definitions.take(header.definitions.length - 1).toList();
  final next = _sumStep(step, terms, tail ? body.declaration : null, header.id);
  if (next == null) return null;
  final changed = _accumulatorIndex(header.parameters, next, counter);
  if (changed == null) return null;
  final sum = header.parameters[changed];
  final ValueId accumulator;
  if (tail) {
    if (!_tailExit(blocks[exitEdge.block]!, exitEdge, sum)) return null;
    accumulator = sum;
  } else {
    if (sum != header.parameters.last ||
        stepEdge.arguments.singleOrNull != sum ||
        exitEdge.arguments.singleOrNull != sum ||
        !_returnsSum(blocks, exitEdge)) {
      return null;
    }
    accumulator = step.parameters.single;
  }
  final captures = [
    for (final param in header.parameters)
      if (param != index && param != sum) param,
  ];
  final value = next[changed];
  final term = _independentTerm(
    terms,
    {index, ...captures},
    accumulator,
    value,
    work,
  );
  if (term == null) return null;
  final parameter = header.parameters.indexOf(term);
  return (
    term: parameter < 0 ? null : (counter, parameter),
    seed: tail ? changed : null,
    range: (name) => _rangeLoop(
      name,
      body.valueLimit,
      (index, accumulator),
      captures,
      terms,
      (next[counter], value),
      test.condition,
      compare is WordEquals,
    ),
  );
}

/// Besides the index, only the accumulator may change between iterations.
int? _accumulatorIndex(List<ValueId> params, List<ValueId> next, int counter) {
  int? changed;
  for (final (i, arg) in params.indexed) {
    if (i == counter || next[i] == arg) continue;
    if (changed != null) return null;
    changed = i;
  }
  return changed;
}

List<ValueId>? _sumStep(
  BasicBlock<MirOp> step,
  List<(ValueId, MirOp)> terms,
  Declaration? self,
  BlockId header,
) {
  if (self == null) {
    final end = step.end;
    if (end is! Jump || end.edge.block != header) return null;
    terms.addAll(step.definitions);
    return end.edge.arguments;
  }
  if (step.parameters.isNotEmpty) return null;
  if (step.definitions.lastOrNull
      case (_, StaticCall(:final target, :final arguments))
      when target == self) {
    terms.addAll(step.definitions.take(step.definitions.length - 1));
    return arguments;
  }
  return null;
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
  List<ValueId> captures,
  List<(ValueId, MirOp)> terms,
  (ValueId, ValueId) next,
  ValueId condition,
  bool equal,
) {
  final low = ValueId(first),
      high = ValueId(first + 1),
      zero = ValueId(first + 2);
  final cursor = ValueId(first + 3), partial = ValueId(first + 4);
  final args = ValueId(first + 5);
  const entry = BlockId(0),
      body = BlockId(1),
      test = BlockId(2),
      done = BlockId(3);
  final step = Edge(body, [cursor, partial]), exit = Edge(done);
  return MirFunction(name, [
    BasicBlock(
      entry,
      [high, low, if (captures.isNotEmpty) args],
      [
        (zero, IntLiteral(0)),
        for (final (i, arg) in captures.indexed) (arg, ReadCell(args, i)),
      ],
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
    return seed.length == entry.parameters.length + 1 &&
        seed.last == zero &&
        entry.parameters.indexed.every((p) => seed[p.$1] == p.$2);
  }
  return false;
}

ValueId? _independentTerm(
  List<(ValueId, MirOp)> terms,
  Set<ValueId> known,
  ValueId sum,
  ValueId next,
  Map<Declaration, ScalarWork> work,
) {
  ValueId? found;
  for (final (id, op) in terms) {
    if (id == next) {
      if (op is! IntAdd) return null;
      final term = op.left == sum
          ? op.right
          : op.right == sum
          ? op.left
          : null;
      if (term == null || !known.contains(term)) return null;
      found = term;
    } else {
      final pure =
          op is ScalarOp || op is StaticCall && work.containsKey(op.target);
      if (!pure || !op.inputs.every(known.contains)) return null;
      known.add(id);
    }
  }
  return found;
}

/// Follow the nonrecursive arm, including the join of a conditional.
/// Only zero and the unmodified accumulator can reach the return.
bool _returnsSum(BlockTable<BasicBlock<MirOp>> blocks, Edge edge) {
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
      case Branch() || Catch() || Stop() || Unreachable():
        return false;
    }
  }
}

// A difference of adjacent sums with equal seeds and invariant arguments
// is its last term when the larger upper limit is positive.
(int, _Leaf)? _difference(MirFunction f, Map<Declaration, MirFunction> bodies) {
  final block = f.blocks.single;
  final ds = block.definitions;
  late final ops = f.operations;
  for (final (id, op) in ds) {
    if (op is! IntSubtract) continue;
    final a = ops[op.left], b = ops[op.right];
    if (a is! StaticCall || b is! StaticCall || a.target != b.target) continue;
    final target = bodies[a.target];
    if (target == null ||
        target.signature.returnsLanes ||
        target.signature.returnsReference ||
        target.signature.references.isNotEmpty) {
      continue;
    }
    final term = _sum(target, const {})?.term;
    if (term == null) continue;
    final (counter, addend) = term;
    final hi = a.arguments[counter], lo = b.arguments[counter];
    final input = f.parameters.indexOf(hi), before = ops[lo];
    if (input < 0 ||
        before is! IntSubtract ||
        before.left != hi ||
        !_literalIs(ops[before.right], 1)) {
      continue;
    }
    bool agrees(int i) {
      if (i == counter || a.arguments[i] == b.arguments[i]) return true;
      final x = ops[a.arguments[i]];
      return x is IntLiteral && _literalIs(ops[b.arguments[i]], x.value);
    }

    if (!a.arguments.asMap().keys.every(agrees)) continue;

    ValueId use(ValueId v) => v == id ? a.arguments[addend] : v;
    final value = use((block.end as Return).value);
    final live = {value}, keep = <(ValueId, MirOp)>[];
    for (final (v, inner) in ds.reversed) {
      if ((op.left == v || op.right == v) && !live.contains(v)) continue;
      if (inner is! ScalarOp) return null;
      if (!live.contains(v)) continue;
      final next = inner.withInputs(use);
      live.addAll(next.inputs);
      keep.add((v, next));
    }
    return (
      input,
      _Leaf(
        f.withBlocks([
          BasicBlock(block.id, block.parameters, keep.reversed, Return(value)),
        ]),
      ),
    );
  }
  return null;
}

// Closed intervals in the nonnegative signed half of the word.
Map<ValueId, (int, int)> _bounds(MirFunction f) {
  final known = <ValueId, (int, int)>{};
  for (final block in f.blocks) {
    for (final (id, op) in block.definitions) {
      switch (op) {
        case IntLiteral(:final value) when value >= 0:
          known[id] = (value, value);
        case IntAnd(:final right):
          if (known[right] case (_, final n)) known[id] = (0, n);
        case IntAdd(:final left, :final right):
          if ((known[left], known[right])
              case ((final l, final h), (final a, final b)) when h + b >= 0) {
            known[id] = (l + a, h + b);
          }
        default:
          break;
      }
    }
  }
  return known;
}
