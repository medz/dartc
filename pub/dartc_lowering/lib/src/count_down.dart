part of '../dartc_lowering.dart';

/// A counter that only steps by one while it is below an invariant bound,
/// and only decides when its loop leaves, becomes the number of passes
/// left plus one. The header subtracts one and leaves at zero, so a target
/// can step and test in one instruction. This happens as the function is
/// lowered, after every analysis has seen the counter, which gets a fresh
/// value so that no fact about it carries over.
///
/// From `i` below `n` the loop passes `n - i` times, which fits 64 bits
/// without a sign, and none from `i` at or above `n`. Entering with that
/// count plus one, wrapped, leaves after as many passes. A step from `i`
/// below `n` cannot wrap, and `n - (i + 1) + 1` is the `n - i` the header
/// computes.
/// The indexes are built again only after a rewrite.
MirFunction _countDownLoops(MirFunction body) {
  var f = body;
  var index = _CountIndex(f);
  for (final header in body.blocks) {
    if (header.end is! Branch) continue;
    if (_countDown(f, index, header.id) case final rewritten?) {
      f = rewritten;
      index = _CountIndex(f);
    }
  }
  return f;
}

final class _CountIndex(final MirFunction f) {
  late final blocks = f.indexBlocks();
  late final ops = f.indexDefinitions();
  late final hasForeignCalls = ops.values.any((op) => op is ForeignCall);
  late final uses = _useCounts(f);
  late final incoming = () {
    final parents = <BlockId, List<BasicBlock<MirOp>>>{};
    for (final b in f.blocks) {
      for (final e in b.end.edges) {
        (parents[e.block] ??= []).add(b);
      }
    }
    return parents;
  }();
}

MirFunction? _countDown(MirFunction f, _CountIndex index, BlockId id) {
  final _CountIndex(:blocks, :ops) = index;
  final header = blocks[id]!;
  if (header.end case Branch(:final condition, :final yes, :final no)) {
    if (ops[condition] case IntLess(left: final i, right: final n)
        when header.parameters.contains(i) &&
            !header.parameters.contains(n) &&
            !header.definitions.any((d) => d.$1 == n)) {
      final uses = index.uses;
      final at = header.parameters.indexOf(i);
      final step = _stepOf(f, ops, i);
      if (step == null ||
          uses[i] != 2 ||
          uses[condition] != 1 ||
          uses[step.id] != 1 ||
          yes.block == no.block ||
          no.block == id ||
          _reachedBefore(blocks, no.block, id).contains(step.block)) {
        return null;
      }
      final stepping = blocks[step.block]!;
      if (!stepping.end.edges.any(
        (e) => e.block == id && e.arguments[at] == step.id,
      )) {
        return null;
      }
      return _countCalls(index, header, at, n, stepping) ??
          _countingDown(f, header, at, n, step.id, condition);
    }
  }
  return null;
}

/// The block and value of the one `i + 1`.
({BlockId block, ValueId id})? _stepOf(
  MirFunction f,
  Map<ValueId, MirOp> ops,
  ValueId i,
) {
  for (final b in f.blocks) {
    for (final (id, op) in b.definitions) {
      if (op case IntAdd(:final left, :final right)
          when left == i && _isOne(ops[right])) {
        return (block: b.id, id: id);
      }
    }
  }
  return null;
}

bool _isOne(MirOp? op) => op is IntLiteral && op.value == 1;

Map<ValueId, int> _useCounts(MirFunction f) {
  final uses = <ValueId, int>{};
  void use(ValueId v) => uses[v] = (uses[v] ?? 0) + 1;
  for (final b in f.blocks) {
    for (final (_, op) in b.definitions) {
      mirInputs(op).forEach(use);
    }
    b.end.inputs.forEach(use);
  }
  return uses;
}

/// The blocks [from] reaches without passing [header].
Set<BlockId> _reachedBefore(
  Map<BlockId, BasicBlock<MirOp>> blocks,
  BlockId from,
  BlockId header,
) {
  final seen = <BlockId>{};
  final pending = [from];
  while (pending.isNotEmpty) {
    final b = pending.removeLast();
    if (b == header || !seen.add(b)) continue;
    pending.addAll(blocks[b]!.end.edges.map((e) => e.block));
  }
  return seen;
}

MirFunction _countingDown(
  MirFunction f,
  BasicBlock<MirOp> header,
  int at,
  ValueId n,
  ValueId step,
  ValueId condition,
) {
  var next = f.valueLimit;
  ValueId fresh() => ValueId(next++);
  final ops = f.indexDefinitions();
  final remaining = fresh(), left = fresh();
  // The count left before each entry from outside the loop.
  Edge enter(Edge edge, List<(ValueId, MirOp)> definitions) {
    if (edge.block != header.id) return edge;
    final start = edge.arguments[at];
    if (start == step) {
      return Edge(edge.block, [...edge.arguments]..[at] = left);
    }
    // From zero, the span is the bound itself.
    final fromZero = switch (ops[start]) {
      IntLiteral(value: 0) => true,
      _ => false,
    };
    final below = fresh(), span = fromZero ? n : fresh(), passes = fresh();
    final one = fresh(), count = fresh();
    definitions.addAll([
      (below, IntLess(start, n)),
      if (!fromZero) (span, IntSubtract(n, start)),
      (passes, IntMultiply(span, below)),
      (one, IntLiteral(1)),
      (count, IntAdd(passes, one)),
    ]);
    return Edge(edge.block, [...edge.arguments]..[at] = count);
  }

  final blocks = <BasicBlock<MirOp>>[];
  for (final b in f.blocks) {
    final definitions = [
      for (final d in b.definitions)
        if (d.$1 != step && (b != header || d.$1 != condition)) d,
    ];
    var end = switch (b.end) {
      Jump(:final edge) => Jump(enter(edge, definitions)),
      Branch(:final condition, :final yes, :final no) => Branch(
        condition,
        enter(yes, definitions),
        enter(no, definitions),
      ),
      final Return end => end,
    };
    if (b == header) {
      final one = fresh(), zero = fresh(), done = fresh();
      definitions.addAll([
        (one, IntLiteral(1)),
        (left, IntSubtract(remaining, one)),
        (zero, IntLiteral(0)),
        (done, WordEquals(left, zero)),
      ]);
      final Branch(:yes, :no) = end as Branch;
      end = Branch(done, no, yes);
    }
    final parameters = b == header
        ? ([...b.parameters]..[at] = remaining)
        : b.parameters;
    blocks.add(BasicBlock(b.id, parameters, definitions, end, cold: b.cold));
  }
  return f.withBlocks(blocks);
}

/// Rotate a counted call. Keep every effect, including checked opens,
/// lookups and closes, inside the cycle. A private binding can be resolved
/// on entry. The signed comparison still skips all work on an empty range.
/// Otherwise n - start is in 1 .. 2^64 - 1, even across signed zero.
MirFunction? _countCalls(
  _CountIndex index,
  BasicBlock<MirOp> header,
  int at,
  ValueId bound,
  BasicBlock<MirOp> body,
) {
  if (!index.hasForeignCalls ||
      header.definitions.length != 1 ||
      body.end is! Jump) {
    return null;
  }
  final Branch(:yes) = header.end as Branch;
  final first = index.blocks[yes.block]!;
  if (first.parameters.isNotEmpty || index.incoming[first.id]!.length != 1) {
    return null;
  }
  final before = index.incoming[header.id]!
      .where((b) => b != body)
      .singleOrNull;
  if (before == null || before.end is! Jump) return null;

  // Follow the unique incoming edges back through checked operations.
  // A side exit must not read a value that now names a final result.
  final route = {body};
  if (first != body) {
    if (!_initialBinding(index, first, body)) {
      var block = body;
      while (block != first) {
        final prev = index.incoming[block.id]?.singleOrNull;
        if (prev == null || !route.add(prev)) return null;
        block = prev;
      }
    }
    for (final id in _reachedBefore(index.blocks, first.id, header.id)) {
      final block = index.blocks[id]!;
      if (!route.contains(block) &&
          _reads(block).any(header.parameters.contains)) {
        return null;
      }
    }
  }
  if (!route.any((b) => b.definitions.any((d) => d.$2 is ForeignCall))) {
    return null;
  }
  return _rotateCall(index, before, header, route, at, bound);
}

/// A resolved slot is private to the caller and never changes again. The
/// first successful resolution must dominate every reuse. A missed lookup,
/// its error and argument evaluation all remain at their original sites.
bool _initialBinding(
  _CountIndex index,
  BasicBlock<MirOp> first,
  BasicBlock<MirOp> call,
) {
  if (index.incoming[call.id]!.length != 2 ||
      call.definitions.any((d) => d.$2 is WriteCell)) {
    return false;
  }
  if ((first.definitions, first.end)
      case (
        [
          (final slot, ForeignSlot()),
          (final read, ReadCell(:final area, slot: 0)),
        ],
        Branch(
          :final condition,
          yes: Edge(:final block, arguments: [final hit]),
          :final no,
        ),
      )
      when area == slot &&
          condition == read &&
          hit == read &&
          block == call.id &&
          index.uses[slot] == 2) {
    final miss = index.blocks[no.block]!;
    if (miss.end is! Branch || index.incoming[miss.id]!.length != 1) {
      return false;
    }
    final Branch(condition: address, :yes) = miss.end as Branch;
    final fill = index.blocks[yes.block]!;
    if (index.incoming[fill.id]!.length != 1) return false;
    if ((fill.definitions, fill.end) case (
      [(_, WriteCell(area: final write, slot: 0, :final value))],
      Jump(edge: Edge(block: final to, arguments: [final word])),
    )) {
      return write == slot && value == address && to == block && word == value;
    }
  }
  return false;
}

MirFunction _rotateCall(
  _CountIndex index,
  BasicBlock<MirOp> before,
  BasicBlock<MirOp> header,
  Set<BasicBlock<MirOp>> route,
  int at,
  ValueId bound,
) {
  final f = index.f;
  final Branch(:condition, :yes, :no) = header.end as Branch;
  final Jump(edge: begin) = before.end as Jump;
  final body = route.first;
  final Jump(edge: back) = body.end as Jump;
  var next = f.valueLimit;
  ValueId fresh() => ValueId(next++);
  final start = begin.arguments[at];
  final count = switch (index.ops[start]) {
    IntLiteral(value: 0) => bound,
    _ => fresh(),
  };
  final loop = BlockId(f.blockLimit), check = BlockId(f.blockLimit + 1);
  final params = header.parameters;
  final inputs = {for (final v in params) v: fresh()};
  ValueId local(ValueId v) => inputs[v] ?? v;
  List<ValueId> outside(List<ValueId> values) => [...values]..removeAt(at);
  final state = [for (final _ in params) fresh()];
  final initial = [...begin.arguments]..[at] = count;
  final after = back.arguments.map(local).toList()..[at] = local(params[at]);
  final one = fresh(), remaining = fresh(), zero = fresh(), done = fresh();
  return f.withBlocks([
    for (final b in f.blocks)
      if (b == before)
        BasicBlock(b.id, b.parameters, [
          ...b.definitions,
          (condition, IntLess(start, bound)),
          if (count != bound) (count, IntSubtract(bound, start)),
        ], Branch(condition, yes, Edge(header.id, outside(begin.arguments))))
      else if (b == route.last) ...[
        BasicBlock(b.id, b.parameters, [], Jump(Edge(loop, initial))),
        for (final part in route.toList().reversed)
          BasicBlock(
            part == b ? loop : part.id,
            part == b ? inputs.values.toList() : part.parameters,
            [
              for (final (id, op) in part.definitions)
                if (id != back.arguments[at]) (id, mapMirInputs(op, local)),
            ],
            part == body
                ? Jump(Edge(check, after))
                : mapTransfer(part.end, local, (id) => id),
          ),
        BasicBlock(
          check,
          state,
          [
            (one, IntLiteral(1)),
            (remaining, IntSubtract(state[at], one)),
            (zero, IntLiteral(0)),
            (done, WordEquals(remaining, zero)),
          ],
          Branch(
            done,
            Edge(header.id, outside(state)),
            Edge(loop, [...state]..[at] = remaining),
          ),
        ),
        BasicBlock(header.id, outside(params), [], Jump(no)),
      ] else if (b != header && !route.contains(b))
        b,
  ]);
}

Iterable<ValueId> _reads(BasicBlock<MirOp> b) => [
  for (final (_, op) in b.definitions) ...mirInputs(op),
  ...b.end.inputs,
];
