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
  ValueTable<MirOp> ops,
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

IntAnd? _lowMask(ValueTable<MirOp> ops, ValueId value) {
  final op = ops[value];
  if (op is! IntAnd) return null;
  final bits = ops[op.right];
  return bits is IntLiteral &&
          bits.value > 0 &&
          bits.value & (bits.value + 1) == 0
      ? op
      : null;
}

/// A masked recurrence can pass the unmasked result around the loop.
/// Addition, subtraction, multiplication and AND preserve congruence
/// modulo 2^k, including through word overflow. Prove the whole use chain
/// ends at the mask. Calls, branches and escaping intermediates disqualify
/// it. Other observers of the header parameter keep its masked copy.
final class _MaskedUpdates(final MirFunction body) {
  final delayed = <ValueId>{};
  late final forwarded = {
    for (final b in body.blocks)
      for (final edge in b.end.edges) ...edge.arguments,
  };
  final jumps = <BlockId, List<ValueId>>{};
  final parameters = <BlockId, List<ValueId>>{};
  final rename = <ValueId, Map<ValueId, ValueId>>{};
  late var next = body.valueLimit;
  late final uses = _useCounts(body);

  // Walk backwards from the masked operand. Single-use definitions
  // form a tree, since every cycle passes through a block parameter.
  ValueId? _first(ValueId input, ValueId raw, ValueTable<MirOp> ops) {
    final pending = [raw];
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (uses[id] != 1) continue;
      final op = ops[id];
      if (op is IntAdd ||
          op is IntSubtract ||
          op is IntMultiply ||
          op is IntAnd) {
        for (final v in op!.inputs) {
          if (v == input) return id;
          pending.add(v);
        }
      }
    }
    return null;
  }

  void carry(BasicBlock<MirOp> header, _LoopGraph graph) {
    final parents = graph.incoming[header.id];
    if (parents == null || parents.length != 2) return;
    final [a, b] = parents;
    final (entry, step) = a.id.index < b.id.index ? (a, b) : (b, a);
    if (entry.id.index >= header.id.index || step.id.index <= header.id.index) {
      return;
    }
    if (entry.end is! Jump || step.end is! Jump) return;
    final start = (entry.end as Jump).edge.arguments;
    final back = (step.end as Jump).edge.arguments;
    for (final (index, result) in back.indexed) {
      if (_lowMask(graph.ops, result) case IntAnd(:final left)) {
        final input = header.parameters[index];
        final first = _first(input, left, graph.ops);
        // Another path through a join still carries the masked word.
        // Splitting it off would keep two states on the recurrence.
        if (first == null || forwarded.contains(input)) continue;
        delayed.add(result);
        final args = jumps[step.id] ??= [...back];
        if (uses[input] == 1) {
          args[index] = left;
          continue;
        }
        // A return after zero trips still needs the original input.
        final raw = ValueId(next++);
        (rename[first] ??= {})[input] = raw;
        (parameters[header.id] ??= [...header.parameters]).add(raw);
        (jumps[entry.id] ??= [...start]).add(start[index]);
        args.add(left);
      }
    }
  }

  BasicBlock<MirOp> apply(BasicBlock<MirOp> b) {
    final args = jumps[b.id];
    final defs = <(ValueId, MirOp)>[];
    for (final (id, op) in b.definitions) {
      // The raw value crosses the allocation already. Compute its masked
      // copy after it so only one of the two needs to survive a refill.
      if (op is NewInstance && delayed.contains(defs.lastOrNull?.$1)) {
        final mask = defs.removeLast();
        defs
          ..add((id, op))
          ..add(mask);
      } else {
        final move = rename[id];
        defs.add((id, move == null ? op : op.withInputs((v) => move[v] ?? v)));
      }
    }
    return b.changed(
      parameters: parameters[b.id] ?? b.parameters,
      definitions: defs,
      end: args == null ? b.end : Jump(Edge((b.end as Jump).edge.block, args)),
    );
  }
}

/// Keep a separate unmasked recurrence for a dynamic trip count.
/// Evaluate a constant number of affine updates by squaring. Reuse value
/// numbers from the removed step. The entry and final test still execute.
MirFunction _foldIntegerLoops(MirFunction f) {
  if (f.blocks.length < 4) return f;
  final graph = _LoopGraph(f);
  final changes = <BlockId, BasicBlock<MirOp>>{};
  _MaskedUpdates? updates;
  for (final header in f.blocks) {
    final test = header.end;
    if (test is! Branch) continue;
    final step = graph.blocks[test.yes.block]!;
    final back = step.end;
    if (graph.incoming[header.id]?.length != 2) continue;
    if (back is! Jump ||
        back.edge.block != header.id ||
        graph.incoming[step.id]!.length != 1 ||
        step.parameters.isNotEmpty) {
      if (header.parameters.isNotEmpty) {
        (updates ??= _MaskedUpdates(f)).carry(header, graph);
      }
      continue;
    }
    final entry = graph.incoming[header.id]!.firstWhere((b) => b != step);
    final ops = graph.ops;
    final loop = _induction(entry.end, header, step, ops);
    if (loop == null || loop.stride != 1) continue;
    final lo = ops[loop.start], hi = ops[loop.stop];
    if (lo is! IntLiteral || hi is! IntLiteral) {
      (updates ??= _MaskedUpdates(f)).carry(header, graph);
      continue;
    }
    final replacement = _foldTrips(
      entry,
      header,
      step,
      ops,
      loop.index,
      lo.value,
      hi.value,
    );
    if (replacement == null) continue;
    changes[entry.id] = replacement;
    changes[header.id] = header.changed(end: Jump(test.no));
  }
  if (changes.isEmpty) {
    return updates == null || updates.jumps.isEmpty
        ? f
        : f.withBlocks(f.blocks.map(updates.apply));
  }
  return f.withBlocks(
    _reachable([for (final b in f.blocks) changes[b.id] ?? b]),
  );
}

BasicBlock<MirOp>? _foldTrips(
  BasicBlock<MirOp> entry,
  BasicBlock<MirOp> header,
  BasicBlock<MirOp> step,
  ValueTable<MirOp> ops,
  int index,
  int start,
  int stop,
) {
  if (start >= stop ||
      header.parameters.length != 2 ||
      header.definitions.any((d) => d.$2 is! IntLess && d.$2 is! IntLiteral)) {
    return null;
  }
  final trips = stop - start;
  if (trips <= 0) return null;
  final x = header.parameters[1 - index];
  final next = (step.end as Jump).edge.arguments[1 - index];
  final mask = switch (ops[next]) {
    IntAnd(:final right) when ops[right] is IntLiteral =>
      (ops[right] as IntLiteral).value,
    _ => -1,
  };
  if (mask & (mask + 1) != 0) return null;
  final update = _formula(step, ops, x, header.parameters[index], next, mask);
  if (update == null) return null;
  final total = _repeatUpdate(update, trips);
  return _enterLast(
    entry,
    step,
    index,
    stop,
    mask,
    total.a & mask,
    (total.b * start + total.c) & mask,
  );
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
  return entry.changed(
    definitions: [...entry.definitions, ...extra],
    end: Jump(Edge(edge.block, args)),
  );
}
