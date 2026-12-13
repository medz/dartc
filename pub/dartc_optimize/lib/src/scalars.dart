part of '../dartc_optimize.dart';

/// A closed scalar computation. The stack bound includes its callees.
/// The iteration count is either constant or the positive part of a parameter.
typedef ScalarWork = ({int stackBytes, int? counter, int iterations});

/// Classifies terminating, nonthrowing call trees, in callee-first order.
/// [scalars] identifies functions whose parameters and result the front end
/// knows are numbers or booleans. An ABI word alone does not establish this.
Map<Declaration, ScalarWork> scalarWork(
  Iterable<MirFunction> functions, {
  required Set<Declaration> scalars,
  required int Function(MirFunction) frameBytes,
}) {
  final waiting = <Declaration, List<MirFunction>>{};
  final missing = <Declaration, int>{};
  final ready = <MirFunction>[];
  for (final body in functions) {
    final id = body.declaration;
    if (!scalars.contains(id) || !_local(body)) continue;
    final calls = body.callees.toSet()..remove(id);
    if (calls.isEmpty) ready.add(body);
    missing[id] = calls.length;
    for (final target in calls) {
      (waiting[target] ??= []).add(body);
    }
  }
  final work = <Declaration, ScalarWork>{};
  while (ready.isNotEmpty) {
    final body = ready.removeLast(), id = body.declaration;
    final counts = _iterations(body, work);
    if (counts == null) continue;
    var peak = 0;
    for (final target in body.callees) {
      if (target == id) continue;
      final bytes = work[target]!.stackBytes;
      if (bytes > peak) peak = bytes;
    }
    work[id] = (
      stackBytes: frameBytes(body) + peak,
      counter: counts.counter,
      iterations: counts.iterations,
    );
    for (final caller in waiting[id] ?? const <MirFunction>[]) {
      final left = missing[caller.declaration]! - 1;
      missing[caller.declaration] = left;
      if (left == 0) ready.add(caller);
    }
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
  IntLess() ||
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
      final counter = _countdown(body);
      return counter == null ? null : (counter: counter, iterations: 0);
    }
  }
  final constants = <ValueId, int>{};
  var iterations = 0;
  for (final (id, op) in body.blocks.first.definitions) {
    if (op is IntLiteral) constants[id] = op.value;
    if (op is! StaticCall) continue;
    final callee = work[op.target]!;
    if (callee.iterations > iterations) iterations = callee.iterations;
    if (callee.counter case final i?) {
      final value = op.arguments[i];
      final index = body.parameters.indexOf(value);
      if (index >= 0) return (counter: index, iterations: 0);
      final n = constants[value] ?? 0;
      if (n > iterations) iterations = n;
    }
  }
  return (counter: null, iterations: iterations);
}

bool _self(MirOp op, MirFunction body) =>
    op is StaticCall && op.target == body.declaration;

/// A sum loop has an entry supplying the initial accumulator. A direct
/// tail call instead re-enters the function with no additional stack.
int? _countdown(MirFunction body) {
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
  final ops = {
    for (final block in body.blocks)
      for (final (id, op) in block.definitions) id: op,
  };
  if (ops.values.any((op) => _self(op, body)) &&
      (loop || _makesFrameStorage(body))) {
    return null;
  }
  if (header.definitions.any((d) => _self(d.$2, body))) return null;
  bool literal(ValueId id, int value) => switch (ops[id]) {
    IntLiteral(value: final v) => v == value,
    _ => false,
  };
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
  final source = loop ? entry.edge.arguments[index] : n;
  final counter = body.parameters.indexOf(source);
  if (counter < 0) return null;
  bool decreases(List<ValueId> args) => switch (ops[args[index]]) {
    IntSubtract(:final left, :final right) => left == n && literal(right, 1),
    IntAdd(:final left, :final right) =>
      left == n && literal(right, -1) || right == n && literal(left, -1),
    _ => false,
  };
  final steps = <BlockId, bool>{};
  for (final block in body.blocks.reversed) {
    if (block == header) break;
    final step = _step(body, block, loop ? header.id : null, steps, decreases);
    if (step == null) return null;
    steps[block.id] = step;
  }
  return steps[end.yes.block] == runsIfTrue &&
          steps[end.no.block] == !runsIfTrue
      ? counter
      : null;
}

/// Every path below the test either returns or repeats, never both.
/// A missing destination in the reverse walk is another cycle.
bool? _step(
  MirFunction body,
  BasicBlock<MirOp> block,
  BlockId? header,
  Map<BlockId, bool> steps,
  bool Function(List<ValueId>) decreases,
) {
  final calls = block.definitions.where((d) => _self(d.$2, body));
  if (calls.isNotEmpty) {
    if (calls.singleOrNull
        case (final id, StaticCall(:final arguments, :final signature))
        when block.definitions.last.$1 == id &&
            block.end is Return &&
            (block.end as Return).value == id &&
            body.signature.returnsDouble == signature.returnsDouble &&
            decreases(arguments)) {
      return true;
    }
    return null;
  }
  return switch (block.end) {
    Return() => false,
    Jump(:final edge) when edge.block == header =>
      decreases(edge.arguments) ? true : null,
    Jump(:final edge) => steps[edge.block],
    Branch(:final yes, :final no) when steps[yes.block] == steps[no.block] =>
      steps[yes.block],
    _ => null,
  };
}
