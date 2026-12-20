part of '../dartc_lowering.dart';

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
