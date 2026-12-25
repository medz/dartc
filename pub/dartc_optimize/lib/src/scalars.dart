part of '../dartc_optimize.dart';

/// A closed scalar computation. The stack bound includes its callees.
/// Cost is at least the larger of the fixed count and the named parameter.
final class const ScalarWork(
  final int stackBytes, {
  required final int? counter,
  required final int iterations,
}) {
  /// Whether the cost can tell that a thread pays.
  bool get isCounted => counter != null || iterations > 0;
}

/// Classifies terminating, nonthrowing call trees, in callee-first order.
/// [scalars] identifies functions whose parameters and result the front end
/// knows are numbers or booleans. An ABI word alone does not establish this.
Map<Declaration, ScalarWork> scalarWork(
  Iterable<MirFunction> functions, {
  required Set<Declaration> scalars,
  required int Function(MirFunction) frameBytes,
}) {
  final bodies = {
    for (final f in functions)
      if (scalars.contains(f.declaration) && _local(f)) f.declaration: f,
  };
  final order = calleeOrder(
    bodies.keys,
    (id) => bodies[id]!.callees.where((callee) => callee != id),
  );
  final work = <Declaration, ScalarWork>{};
  next:
  for (final id in order) {
    final body = bodies[id]!;
    var peak = 0;
    for (final target in body.callees) {
      if (target == id) continue;
      final child = work[target];
      if (child == null) continue next;
      if (child.stackBytes > peak) peak = child.stackBytes;
    }
    final counts = _iterations(body, work);
    if (counts == null) continue;
    work[id] = ScalarWork(
      frameBytes(body) + peak,
      counter: counts.counter,
      iterations: counts.iterations,
    );
  }
  return work;
}

bool _local(MirFunction body) {
  final cells = <ValueId>{}, objects = <ValueId>{}, records = <ValueId>{};
  final constants = <ValueId>{};
  for (final block in body.blocks) {
    for (final (id, op) in block.definitions) {
      switch (op) {
        case ScalarOp():
          break;
        // One that gives several words gives numbers, or it is no candidate.
        case StaticCall():
          records.add(id);
        case NewCells():
          cells.add(id);
        case NewInstance(storage: .frame):
          objects.add(id);
        case ConstructRecord():
          records.add(id);
        case ConstantReference():
          constants.add(id);
        case ReadElement(:final array, reference: false)
            when constants.contains(array):
          break;
        case ProjectRecord(:final record) when records.contains(record):
          break;
        case ReadCell(:final area) || WriteCell(:final area)
            when cells.contains(area):
          break;
        case ClassTag(:final receiver) ||
                ReadField(:final receiver, reference: false) ||
                WriteField(:final receiver, reference: false)
            when objects.contains(receiver):
          break;
        default:
          return false;
      }
    }
  }
  return true;
}

final class const _Count(final int? counter, final int iterations);

/// The ways back in loops that end by themselves: a number is positive at the
/// top, and each iteration makes it smaller.
Set<(BlockId, BlockId)> _returnsOfEnding(
  MirFunction body,
  Dominators<MirOp> dominators,
) {
  final ops = body.operations;
  final blocks = body.blockTable;
  final result = <(BlockId, BlockId)>{};
  for (final MapEntry(key: id, value: loop) in dominators.loops.entries) {
    final header = blocks[id]!, end = header.end;
    if (end is! Branch) continue;
    final (test, :holds) = _comparison(end.condition, ops);
    final (yes, no) = (
      loop.contains(end.yes.block),
      loop.contains(end.no.block),
    );
    final (counter, positive) = switch (test) {
      IntLess(:final left, :final right) when _literalIs(ops[left], 0) => (
        right,
        holds,
      ),
      IntLess(:final left, :final right) when _literalIs(ops[right], 1) => (
        left,
        !holds,
      ),
      _ => (null, false),
    };
    if (counter == null || yes == no || yes != positive) continue;
    final index = header.parameters.indexOf(counter);
    bool falls(Edge edge) => switch (ops[edge.arguments[index]]) {
      IntAdd(:final left, :final right) =>
        left == counter && _within(ops[right], -(1 << 62), -1),
      IntSubtract(:final left, :final right) =>
        left == counter && _within(ops[right], 1, 1 << 62),
      IntShiftRight(:final left, :final right) =>
        left == counter && _within(ops[right], 1, 1 << 62),
      _ => false,
    };
    final ways = [
      for (final from in loop)
        for (final edge in blocks[from]!.end.edges)
          if (edge.block == id) (from, edge),
    ];
    if (index >= 0 && ways.every((w) => falls(w.$2))) {
      result.addAll([for (final (from, _) in ways) (from, id)]);
    }
  }
  return result;
}

bool _within(MirOp? op, int low, int high) =>
    op is IntLiteral && low <= op.value && op.value <= high;

/// A forward graph terminates once all its callees do. A wrapper inherits
/// the cost of an unconditional call from its entry block. Use a lower
/// bound rather than adding counts that can overflow a native word.
_Count? _iterations(MirFunction body, Map<Declaration, ScalarWork> work) {
  final dominators = body.dominators;
  final ending = _returnsOfEnding(body, dominators);
  final seen = <BlockId>{}, blocks = body.blockTable;
  var ends = true, forward = true;
  for (final id in dominators.order) {
    seen.add(id);
    final block = blocks[id]!;
    for (final edge in block.end.edges.where((e) => seen.contains(e.block))) {
      forward = false;
      ends &= ending.contains((id, edge.block));
    }
    if (block.definitions.any((d) => _self(d.$2, body))) ends = forward = false;
  }
  if (!forward) {
    final count = _countedWork(body, ending, allowIncreasing: true);
    if (count != null || !ends) return count;
  }
  final constants = <ValueId, int>{};
  var iterations = 0;
  int? counter;
  for (final (id, op) in body.blocks.first.definitions) {
    if (op is IntLiteral) constants[id] = op.value;
    if (op is! StaticCall) continue;
    final callee = work[op.target]!;
    if (callee.iterations > iterations) iterations = callee.iterations;
    if (callee.counter case final i?) {
      final value = op.arguments[i];
      final index = body.parameters.indexOf(value);
      if (index >= 0) counter ??= index;
      final n = constants[value] ?? 0;
      if (n > iterations) iterations = n;
    }
  }
  return _Count(counter, iterations);
}

bool _self(MirOp op, MirFunction body) =>
    op is StaticCall && op.target == body.declaration;

/// A sum loop has an entry supplying the initial accumulator. A direct
/// tail call instead re-enters the function with no additional stack.
_Count? _countedWork(
  MirFunction body,
  Set<(BlockId, BlockId)> ending, {
  required bool allowIncreasing,
}) {
  final first = body.blocks.first;
  final entry = first.end;
  final loop = entry is Jump;
  if (loop &&
      (body.blocks.length < 2 || entry.edge.block != body.blocks[1].id)) {
    return null;
  }
  final header = loop ? body.blocks[1] : first;
  final ops = body.operations;
  if (ops.values.any((op) => _self(op, body)) &&
      (loop || _makesFrameStorage(body))) {
    return null;
  }
  if (header.definitions.any((d) => _self(d.$2, body))) return null;
  if (allowIncreasing && loop) {
    final count = _testedLast(body, header, entry.edge, ops, ending);
    if (count != null) return count;
  }
  final end = header.end;
  if (end is! Branch) return null;
  if (allowIncreasing && loop && body.blocks.length == 6) {
    final parameter = _groupedCounter(body, ops);
    if (parameter != null) return _Count(parameter, 0);
  }
  if (allowIncreasing && loop) {
    final (test, :holds) = _comparison(end.condition, ops);
    if (test is IntLess) {
      final index = header.parameters.indexOf(test.left);
      bool advances(List<ValueId> args) =>
          _isNext(ops[args[index]], test.left, ops);
      // From zero, a unit step cannot wrap before reaching a positive
      // signed bound. Both arms of a conditional update must still step.
      if (index >= 0 &&
          _literalIs(ops[entry.edge.arguments[index]], 0) &&
          _paths(body, header, end, holds, advances, ending)) {
        return _countTo(body, test.right, ops);
      }
    }
  }
  final counter = _countdown(
    body,
    header,
    end,
    ops,
    loop ? entry.edge : null,
    ending,
  );
  return counter == null ? null : _Count(counter, 0);
}

/// The comparison that [condition] makes, and its result where [condition]
/// is true. The front end compares the opposite test with zero.
(MirOp?, {bool holds}) _comparison(ValueId condition, ValueTable<MirOp> ops) =>
    switch (ops[condition]) {
      WordEquals(:final left, :final right)
          when ops[left] is IntLess && _literalIs(ops[right], 0) =>
        (ops[left], holds: false),
      final test => (test, holds: true),
    };

bool _isNext(MirOp? op, ValueId counter, ValueTable<MirOp> ops) =>
    op is IntAdd && op.left == counter && _literalIs(ops[op.right], 1);

/// The bound is the same in every iteration only outside the loop.
_Count? _countTo(MirFunction body, ValueId bound, ValueTable<MirOp> ops) {
  final parameter = body.parameters.indexOf(bound);
  if (parameter >= 0) return _Count(parameter, 0);
  return switch (ops[bound]) {
    IntLiteral(:final value) => _Count(null, value < 0 ? 0 : value),
    _ => null,
  };
}

/// A loop that repeats only once its next count, from zero in unit steps,
/// is below a fixed bound. The first iteration needs no test, and no step
/// that passes one can wrap.
_Count? _testedLast(
  MirFunction body,
  BasicBlock<MirOp> header,
  Edge entry,
  ValueTable<MirOp> ops,
  Set<(BlockId, BlockId)> ending,
) {
  for (final (index, start) in entry.arguments.indexed) {
    if (!_literalIs(ops[start], 0)) continue;
    final counter = header.parameters[index];
    ValueId? bound;
    bool continues(Branch end, bool ifTrue) {
      final (test, :holds) = _comparison(end.condition, ops);
      return test is IntLess &&
          holds == ifTrue &&
          _isNext(ops[test.left], counter, ops) &&
          (bound ??= test.right) == test.right;
    }

    final paths = _follow(
      body,
      header,
      (args) => _isNext(ops[args[index]], counter, ops),
      ending,
      continues,
    );
    if (paths?[header.id] == _Path.tested) return _countTo(body, bound!, ops);
  }
  return null;
}

/// A counted loop split into whole groups and a scalar tail. Re-establish
/// both bounds on the emitted graph. A positive multiple of the stride
/// is reachable from zero without overflow. The tail advances by one.
int? _groupedCounter(MirFunction body, ValueTable<MirOp> ops) {
  final [entry, top, group, tail, step, exit] = body.blocks;
  final first = _induction(entry.end, top, group, ops);
  if (first == null ||
      first.stride & (first.stride - 1) != 0 ||
      !_literalIs(ops[first.start], 0) ||
      (top.end as Branch).no.block != tail.id ||
      exit.end is! Return) {
    return null;
  }
  final bound = ops[first.stop];
  if (bound is! IntAnd || !_literalIs(ops[bound.right], -first.stride)) {
    return null;
  }
  final last = _induction(Jump((top.end as Branch).no), tail, step, ops);
  if (last == null ||
      last.start != top.parameters[first.index] ||
      last.stride != 1 ||
      last.stop != bound.left ||
      (tail.end as Branch).no.block != exit.id) {
    return null;
  }
  final index = body.parameters.indexOf(last.stop);
  return index < 0 ? null : index;
}

int? _countdown(
  MirFunction body,
  BasicBlock<MirOp> header,
  Branch end,
  ValueTable<MirOp> ops,
  Edge? entry,
  Set<(BlockId, BlockId)> ending,
) {
  bool literal(ValueId id, int value) => _literalIs(ops[id], value);
  final (test, :holds) = _comparison(end.condition, ops);
  final (ValueId n, bool runsIfHolds) = switch (test) {
    IntLess(:final left, :final right) when literal(right, 1) => (left, false),
    IntLess(:final left, :final right) when literal(left, 0) => (right, true),
    WordEquals(:final left, :final right) when literal(right, 0) => (
      left,
      false,
    ),
    WordEquals(:final left, :final right) when literal(left, 0) => (
      right,
      false,
    ),
    _ => (const ValueId(-1), false),
  };
  final index = header.parameters.indexOf(n);
  if (index < 0) return null;
  final source = entry?.arguments[index] ?? n;
  final counter = body.parameters.indexOf(source);
  if (counter < 0) return null;
  bool decreases(List<ValueId> args) => switch (ops[args[index]]) {
    IntSubtract(:final left, :final right) => left == n && literal(right, 1),
    IntAdd(:final left, :final right) =>
      left == n && literal(right, -1) || right == n && literal(left, -1),
    _ => false,
  };
  return _paths(body, header, end, runsIfHolds == holds, decreases, ending)
      ? counter
      : null;
}

/// What every path from a block does: returns, begins another iteration,
/// passes a test that allows one, or goes round a loop inside that ends.
enum _Path() {
  returns,
  repeats,
  tested,
  rounds,
}

bool _paths(
  MirFunction body,
  BasicBlock<MirOp> header,
  Branch end,
  bool runsIfTrue,
  bool Function(List<ValueId>) advances,
  Set<(BlockId, BlockId)> ending,
) {
  final paths = _follow(body, header, advances, ending);
  final (runs, leaves) = runsIfTrue ? (end.yes, end.no) : (end.no, end.yes);
  return paths?[runs.block] == _Path.repeats &&
      paths?[leaves.block] == _Path.returns;
}

/// The path of each block after [header], and of the header too if its
/// test is not the loop's own but one that [continues] finds later.
Map<BlockId, _Path>? _follow(
  MirFunction body,
  BasicBlock<MirOp> header,
  bool Function(List<ValueId>) advances,
  Set<(BlockId, BlockId)> ending, [
  bool Function(Branch, bool)? continues,
]) {
  final paths = <BlockId, _Path>{};
  final blocks = body.blockTable;
  for (final id in body.dominators.order.reversed) {
    final block = blocks[id]!;
    if (block == header && continues == null) break;
    final path = _step(
      body,
      block,
      header == body.blocks.first ? null : header.id,
      paths,
      advances,
      ending,
      continues,
    );
    if (path == null) return null;
    paths[block.id] = path;
    if (block == header) break;
  }
  return paths;
}

/// The counter starts with the entry argument. Each trip through the true
/// arm adds a positive literal. Its signed bound must be invariant at the caller.
({int index, ValueId start, ValueId stop, int stride})? _induction(
  Transfer start,
  BasicBlock<MirOp> header,
  BasicBlock<MirOp> step,
  ValueTable<MirOp> ops,
) {
  final test = header.end, back = step.end;
  if (start is! Jump ||
      start.edge.block != header.id ||
      test is! Branch ||
      test.yes.block != step.id ||
      test.no.block == step.id ||
      back is! Jump ||
      back.edge.block != header.id) {
    return null;
  }
  final less = ops[test.condition];
  if (less is! IntLess) return null;
  final index = header.parameters.indexOf(less.left);
  if (index < 0) return null;
  final next = ops[back.edge.arguments[index]];
  if (next is! IntAdd || next.left != less.left) return null;
  final stride = ops[next.right];
  if (stride is! IntLiteral || stride.value <= 0) return null;
  return (
    index: index,
    start: start.edge.arguments[index],
    stop: less.right,
    stride: stride.value,
  );
}

bool _literalIs(MirOp? op, int n) => op is IntLiteral && op.value == n;

/// Every path below the test either returns or repeats, never both.
/// A missing destination in the reverse walk is another cycle.
_Path? _step(
  MirFunction body,
  BasicBlock<MirOp> block,
  BlockId? header,
  Map<BlockId, _Path> paths,
  bool Function(List<ValueId>) advances,
  Set<(BlockId, BlockId)> ending,
  bool Function(Branch, bool)? continues,
) {
  final calls = block.definitions.where((d) => _self(d.$2, body));
  if (calls.isNotEmpty) {
    if (calls.singleOrNull
        case (final id, StaticCall(:final arguments, :final signature))
        when block.definitions.last.$1 == id &&
            block.end is Return &&
            (block.end as Return).value == id &&
            body.signature.returnsDouble == signature.returnsDouble &&
            advances(arguments)) {
      return .repeats;
    }
    return null;
  }
  _Path? after(Edge edge) => edge.block == header
      ? (advances(edge.arguments) ? .repeats : null)
      : ending.contains((block.id, edge.block))
      ? .rounds
      : paths[edge.block];
  switch (block.end) {
    case Return():
      return .returns;
    case Jump(:final edge):
      return after(edge);
    case final Branch end:
      final yes = after(end.yes), no = after(end.no);
      if (yes == no || no == .rounds) return yes;
      if (yes == .rounds) return no;
      final repeats =
          yes == .repeats && no == .returns ||
          yes == .returns && no == .repeats;
      return repeats && (continues?.call(end, yes == .repeats) ?? false)
          ? .tested
          : null;
    case Catch() || Stop() || Unreachable():
      return null;
  }
}

/// A closed count and invariant arguments. The call can still have effects
/// and must execute once per iteration in the original order.
typedef FixedCall = ({StaticCall call, int count, Map<ValueId, int> literals});

FixedCall? repeatedCall(MirFunction owner) {
  if (owner.blocks.length != 4) return null;
  final [entry, head, step, exit] = owner.blocks;
  if (head.parameters.length != 1 ||
      step.parameters.isNotEmpty ||
      exit.parameters.isNotEmpty ||
      exit.end is! Return) {
    return null;
  }

  final defs = owner.operations;
  StaticCall? call;
  for (final b in owner.blocks) {
    for (final (_, op) in b.definitions) {
      switch (op) {
        case IntLiteral() || NullLiteral() || IntLess() || IntAdd():
          break;
        case StaticCall() when b == step && call == null:
          call = op;
        default:
          return null;
      }
    }
  }
  if (call == null || defs[(exit.end as Return).value] is! NullLiteral) {
    return null;
  }
  final counter = _induction(entry.end, head, step, defs);
  if (counter == null || (head.end as Branch).no.block != exit.id) return null;
  final from = defs[counter.start], to = defs[counter.stop];
  if (from is! IntLiteral ||
      to is! IntLiteral ||
      from.value < 0 ||
      from.value >= to.value ||
      to.value - 1 > 0x7fffffffffffffff - counter.stride) {
    return null;
  }
  final count = (to.value - 1 - from.value) ~/ counter.stride + 1;
  if (count < 2) return null;
  final literals = <ValueId, int>{};
  for (final id in call.arguments) {
    if (owner.parameters.contains(id)) continue;
    final op = defs[id];
    if (op is! IntLiteral) return null;
    literals[id] = op.value;
  }
  return (call: call, count: count, literals: literals);
}
