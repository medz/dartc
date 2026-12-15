part of '../dartc_optimize.dart';

/// A scalar update a*x + b*i + c. All operations wrap at the word width.
/// Discarding high bits is also valid when only a low prefix is observed.
final class const _Affine(final int a, final int b, final int c) {
  bool get constant => a == 0 && b == 0;
  _Affine scale(int k) => _Affine(k * a, k * b, k * c);
  _Affine operator +(_Affine y) => _Affine(a + y.a, b + y.b, c + y.c);

  _Affine? product(_Affine y) => constant
      ? y.scale(c)
      : y.constant
      ? scale(y.c)
      : null;
}

// Compose two segments. The second sees the counter advanced by the
// length of the first. Each round consumes one bit of the trip count.
_Affine _repeatUpdate(_Affine update, int trips) {
  _Affine then(_Affine first, _Affine next, int distance) =>
      first.scale(next.a) + _Affine(0, next.b, next.b * distance + next.c);

  var result = const _Affine(1, 0, 0), done = 0, length = 1;
  while (trips != 0) {
    if (trips.isOdd) {
      result = then(result, update, done);
      done += length;
    }
    trips >>= 1;
    if (trips == 0) break;
    update = then(update, update, length);
    length *= 2;
  }
  return result;
}

/// Only the accumulator and the induction variable can vary. Require
/// every operation in the step to be pure, including unused definitions.
_Affine? _formula(
  BasicBlock<MirOp> step,
  Map<ValueId, MirOp> ops,
  ValueId x,
  ValueId i,
  ValueId result,
  int mask,
) {
  final values = {x: const _Affine(1, 0, 0), i: const _Affine(0, 1, 0)};
  _Affine? get(ValueId v) =>
      values[v] ??
      switch (ops[v]) {
        IntLiteral(:final value) => _Affine(0, 0, value),
        _ => null,
      };
  for (final (id, op) in step.definitions) {
    if (op is IntLiteral) continue;
    final pair = switch (op) {
      IntAdd(:final left, :final right) ||
      IntSubtract(:final left, :final right) ||
      IntMultiply(:final left, :final right) ||
      IntAnd(:final left, :final right) => (left, right),
      _ => null,
    };
    if (pair == null) return null;
    final left = get(pair.$1), right = get(pair.$2);
    if (left == null || right == null) return null;
    final next = switch (op) {
      IntAdd() => left + right,
      IntSubtract() => left + right.scale(-1),
      IntMultiply() => left.product(right),
      IntAnd() when right.constant && right.c & mask == mask => left,
      _ => null,
    };
    if (next == null) return null;
    values[id] = next;
  }
  return get(result);
}

/// Evaluate a constant number of affine updates by squaring. Reuse value
/// numbers from the removed step. The entry and final test still execute.
MirFunction foldIntegerLoops(MirFunction f) {
  if (f.blocks.length < 4) return f;
  late final blocks = {for (final b in f.blocks) b.id: b};
  late final incoming = _predecessors(f);
  late final ops = {
    for (final b in f.blocks)
      for (final (v, op) in b.definitions) v: op,
  };
  final changes = <BlockId, BasicBlock<MirOp>>{};
  for (final header in f.blocks) {
    final test = header.end;
    if (test is! Branch || header.parameters.length != 2) continue;
    final step = blocks[test.yes.block]!;
    final back = step.end;
    if (back is! Jump ||
        back.edge.block != header.id ||
        incoming[header.id]!.length != 2 ||
        incoming[step.id]!.length != 1 ||
        step.parameters.isNotEmpty ||
        header.definitions.any(
          (d) => d.$2 is! IntLess && d.$2 is! IntLiteral,
        )) {
      continue;
    }
    final entry = incoming[header.id]!.firstWhere((b) => b != step);
    final loop = _induction(entry, header, step, ops);
    if (loop == null || loop.stride != 1) continue;
    final lo = ops[loop.start], hi = ops[loop.stop];
    if (lo is! IntLiteral || hi is! IntLiteral || lo.value >= hi.value) {
      continue;
    }
    final trips = hi.value - lo.value;
    if (trips <= 0) continue;
    final x = header.parameters[1 - loop.index];
    final next = back.edge.arguments[1 - loop.index];
    final mask = switch (ops[next]) {
      IntAnd(:final right) when ops[right] is IntLiteral =>
        (ops[right] as IntLiteral).value,
      _ => -1,
    };
    if (mask & (mask + 1) != 0) continue;
    final update = _formula(
      step,
      ops,
      x,
      header.parameters[loop.index],
      next,
      mask,
    );
    if (update == null) continue;
    final total = _repeatUpdate(update, trips);
    final replacement = _enterLast(
      entry,
      step,
      loop.index,
      hi.value,
      mask,
      total.a & mask,
      (total.b * lo.value + total.c) & mask,
    );
    if (replacement == null) continue;
    changes[entry.id] = replacement;
    changes[header.id] = BasicBlock(
      header.id,
      header.parameters,
      header.definitions,
      Jump(test.no),
      cold: header.cold,
    );
  }
  if (changes.isEmpty) return f;
  return f.withBlocks(_reachable(f.blocks.map((b) => changes[b.id] ?? b)));
}

Map<BlockId, List<BasicBlock<MirOp>>> _predecessors(MirFunction f) {
  final entries = <BlockId, List<BasicBlock<MirOp>>>{};
  for (final b in f.blocks) {
    for (final edge in b.end.edges) {
      (entries[edge.block] ??= []).add(b);
    }
  }
  return entries;
}

BasicBlock<MirOp>? _enterLast(
  BasicBlock<MirOp> entry,
  BasicBlock<MirOp> step,
  int index,
  int stop,
  int mask,
  int factor,
  int offset,
) {
  final edge = (entry.end as Jump).edge;
  final args = edge.arguments.toList();
  final extra = <(ValueId, MirOp)>[];
  ValueId append(MirOp op) {
    final id = step.definitions[extra.length].$1;
    extra.add((id, op));
    return id;
  }

  final cost = factor == 0
      ? 1
      : (factor == 1 ? 0 : 2) + (offset == 0 ? 0 : 2) + (mask == -1 ? 0 : 2);
  if (step.definitions.length < 1 + cost) return null;
  args[index] = append(IntLiteral(stop));
  var value = args[1 - index];
  if (factor == 0) {
    value = append(IntLiteral(offset));
  } else {
    if (factor != 1) {
      value = append(IntMultiply(value, append(IntLiteral(factor))));
    }
    if (offset != 0) value = append(IntAdd(value, append(IntLiteral(offset))));
    if (mask != -1) value = append(IntAnd(value, append(IntLiteral(mask))));
  }
  args[1 - index] = value;
  return BasicBlock(
    entry.id,
    entry.parameters,
    [...entry.definitions, ...extra],
    Jump(Edge(edge.block, args)),
    cold: entry.cold,
  );
}
