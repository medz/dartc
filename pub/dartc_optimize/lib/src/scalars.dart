part of '../dartc_optimize.dart';

/// A closed scalar computation. The stack bound includes its callees.
/// Cost is at least the larger of the fixed count and the named parameter.
typedef ScalarWork = ({int stackBytes, int? counter, int iterations});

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
    (id) => bodies[id]!.callees..remove(id),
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
    work[id] = (
      stackBytes: frameBytes(body) + peak,
      counter: counts.counter,
      iterations: counts.iterations,
    );
  }
  return work;
}

/// These operations read only their inputs. In particular neither the stack
/// nor the isolate's bindings and heap are implicit inputs.
bool _arithmetic(MirOp op) => switch (op) {
  IntLiteral() ||
  NullLiteral() ||
  IntToDouble() ||
  DoubleSqrt() ||
  IntAdd() ||
  IntSubtract() ||
  IntMultiply() ||
  IntAnd() ||
  IntShiftLeft() ||
  IntModulo() ||
  IntQuotient() ||
  IntLess() ||
  IntBelow() ||
  DoubleEquals() ||
  NumericCall() ||
  IntDoubleEquals() ||
  WordEquals() ||
  IsNull() => true,
  _ => false,
};

bool _local(MirFunction body) {
  final cells = <ValueId>{}, objects = <ValueId>{}, records = <ValueId>{};
  for (final block in body.blocks) {
    for (final (id, op) in block.definitions) {
      if (_arithmetic(op) || op is StaticCall) continue;
      switch (op) {
        case NewCells():
          cells.add(id);
        case NewInstance(storage: .frame):
          objects.add(id);
        case ConstructRecord():
          records.add(id);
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

typedef _Count = ({int? counter, int iterations});

/// A forward graph terminates once all its callees do. A wrapper inherits
/// the cost of an unconditional call from its entry block. Use a lower
/// bound rather than adding counts that can overflow a native word.
_Count? _iterations(MirFunction body, Map<Declaration, ScalarWork> work) {
  final seen = <BlockId>{};
  for (final block in body.blocks) {
    seen.add(block.id);
    if (block.end.edges.any((edge) => seen.contains(edge.block)) ||
        block.definitions.any((d) => _self(d.$2, body))) {
      return _countedWork(body, allowIncreasing: true);
    }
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
  return (counter: counter, iterations: iterations);
}

bool _self(MirOp op, MirFunction body) =>
    op is StaticCall && op.target == body.declaration;

/// A sum loop has an entry supplying the initial accumulator. A direct
/// tail call instead re-enters the function with no additional stack.
_Count? _countedWork(MirFunction body, {required bool allowIncreasing}) {
  final first = body.blocks.first;
  final entry = first.end;
  final loop = entry is Jump;
  if (loop &&
      (body.blocks.length < 2 || entry.edge.block != body.blocks[1].id)) {
    return null;
  }
  final header = loop ? body.blocks[1] : first;
  final end = header.end;
  if (end is! Branch) return null;
  final ops = body.indexDefinitions();
  if (ops.values.any((op) => _self(op, body)) &&
      (loop || _makesFrameStorage(body))) {
    return null;
  }
  if (header.definitions.any((d) => _self(d.$2, body))) return null;
  if (allowIncreasing && loop && body.blocks.length == 6) {
    final parameter = _groupedCounter(body, ops);
    if (parameter != null) return (counter: parameter, iterations: 0);
  }
  if (allowIncreasing && loop) {
    final test = ops[end.condition];
    if (test is IntLess) {
      final index = header.parameters.indexOf(test.left);
      bool advances(List<ValueId> args) => switch (ops[args[index]]) {
        IntAdd(:final left, :final right) =>
          left == test.left && _literalIs(ops[right], 1),
        _ => false,
      };
      // From zero, a unit step cannot wrap before reaching a positive
      // signed bound. Both arms of a conditional update must still step.
      if (index >= 0 &&
          _literalIs(ops[entry.edge.arguments[index]], 0) &&
          _paths(body, header, end, true, advances)) {
        final parameter = body.parameters.indexOf(test.right);
        if (parameter >= 0) return (counter: parameter, iterations: 0);
        if (ops[test.right] case IntLiteral(:final value)) {
          return (counter: null, iterations: value < 0 ? 0 : value);
        }
      }
    }
  }
  final counter = _countdown(body, header, end, ops, loop ? entry.edge : null);
  return counter == null ? null : (counter: counter, iterations: 0);
}

/// A counted loop split into whole groups and a scalar tail. Re-establish
/// both bounds on the emitted graph. A positive multiple of the stride
/// is reachable from zero without overflow. The tail advances by one.
int? _groupedCounter(MirFunction body, Map<ValueId, MirOp> ops) {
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
  Map<ValueId, MirOp> ops,
  Edge? entry,
) {
  bool literal(ValueId id, int value) => _literalIs(ops[id], value);
  final test = ops[end.condition];
  final (ValueId n, bool runsIfTrue) = switch (test) {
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
  return _paths(body, header, end, runsIfTrue, decreases) ? counter : null;
}

bool _paths(
  MirFunction body,
  BasicBlock<MirOp> header,
  Branch end,
  bool runsIfTrue,
  bool Function(List<ValueId>) advances,
) {
  final steps = <BlockId, bool>{};
  for (final block in body.blocks.reversed) {
    if (block == header) break;
    final step = _step(
      body,
      block,
      header == body.blocks.first ? null : header.id,
      steps,
      advances,
    );
    if (step == null) return false;
    steps[block.id] = step;
  }
  return steps[end.yes.block] == runsIfTrue &&
      steps[end.no.block] == !runsIfTrue;
}

/// The counter starts with the entry argument. Each trip through the true
/// arm adds a positive literal. Its signed bound must be invariant at the caller.
({int index, ValueId start, ValueId stop, int stride})? _induction(
  Transfer start,
  BasicBlock<MirOp> header,
  BasicBlock<MirOp> step,
  Map<ValueId, MirOp> ops,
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
bool? _step(
  MirFunction body,
  BasicBlock<MirOp> block,
  BlockId? header,
  Map<BlockId, bool> steps,
  bool Function(List<ValueId>) advances,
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
      return true;
    }
    return null;
  }
  return switch (block.end) {
    Return() => false,
    Jump(:final edge) when edge.block == header =>
      advances(edge.arguments) ? true : null,
    Jump(:final edge) => steps[edge.block],
    Branch(:final yes, :final no) when steps[yes.block] == steps[no.block] =>
      steps[yes.block],
    _ => null,
  };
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

  final defs = <ValueId, MirOp>{};
  StaticCall? call;
  for (final b in owner.blocks) {
    for (final (id, op) in b.definitions) {
      switch (op) {
        case IntLiteral() || NullLiteral() || IntLess() || IntAdd():
          break;
        case StaticCall() when b == step && call == null:
          call = op;
        default:
          return null;
      }
      defs[id] = op;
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
