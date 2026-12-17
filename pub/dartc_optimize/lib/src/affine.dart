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
  int mask, [
  ValueId? observation,
]) {
  final values = {x: const _Affine(1, 0, 0), i: const _Affine(0, 1, 0)};
  _Affine? get(ValueId v) =>
      values[v] ??
      switch (ops[v]) {
        IntLiteral(:final value) => _Affine(0, 0, value),
        _ => null,
      };
  for (final (id, op) in step.definitions) {
    if (op is IntLiteral || id == observation) continue;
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

/// A loop can feed unmasked arithmetic back to itself and still observe
/// the masked word on every trip. Addition, subtraction, multiplication
/// and AND respect congruence modulo 2^k, including after word overflow.
/// No other operation or outgoing edge may see a modified intermediate.
(int, ValueId)? _maskedUpdate(
  BasicBlock<MirOp> header,
  BasicBlock<MirOp> step,
  Edge back,
  Map<ValueId, MirOp> ops,
) {
  for (final (index, result) in back.arguments.indexed) {
    if (ops[result] case IntAnd(:final left, :final right)
        when ops[right] is IntLiteral) {
      final mask = (ops[right] as IntLiteral).value;
      if (mask <= 0 || mask & (mask + 1) != 0) continue;
      final partial = {header.parameters[index]};
      var feeds = false;
      for (final (id, op) in step.definitions) {
        if (!mirInputs(op).any(partial.contains)) continue;
        if (id == result) {
          feeds = true;
        } else if (op is IntAdd ||
            op is IntSubtract ||
            op is IntMultiply ||
            op is IntAnd) {
          partial.add(id);
        } else {
          return null;
        }
      }
      if (feeds &&
          left != header.parameters[index] &&
          !back.arguments.any(partial.contains)) {
        return (index, left);
      }
    }
  }
  return null;
}

// Preserve the original parameter for observers (including the zero-trip
// exit). The extra parameter feeds only the proven low-bit computation.
void _carryRaw(
  Map<BlockId, BasicBlock<MirOp>> changes,
  BasicBlock<MirOp> entry,
  BasicBlock<MirOp> header,
  BasicBlock<MirOp> step,
  Edge back,
  (int, ValueId) update,
  ValueId carry,
) {
  final (index, raw) = update;

  final start = (entry.end as Jump).edge;
  changes[entry.id] = BasicBlock(
    entry.id,
    entry.parameters,
    entry.definitions,
    Jump(Edge(header.id, [...start.arguments, start.arguments[index]])),
    cold: entry.cold,
  );
  changes[header.id] = BasicBlock(
    header.id,
    [...header.parameters, carry],
    header.definitions,
    header.end,
    cold: header.cold,
  );
  final x = header.parameters[index];
  changes[step.id] = BasicBlock(
    step.id,
    step.parameters,
    [
      for (final (id, op) in step.definitions)
        (id, mapMirInputs(op, (v) => v == x ? carry : v)),
    ],
    Jump(Edge(header.id, [...back.arguments, raw])),
    cold: step.cold,
  );
}

/// Keep a separate unmasked recurrence for a dynamic trip count.
/// Evaluate a constant number of affine updates by squaring. Reuse value
/// numbers from the removed step. The entry and final test still execute.
MirFunction foldIntegerLoops(MirFunction f, int addShift) {
  if (f.blocks.length < 4) return f;
  final graph = _LoopGraph(f);
  final changes = <BlockId, BasicBlock<MirOp>>{};
  var fresh = f.valueLimit;
  for (final header in f.blocks) {
    final test = header.end;
    if (test is! Branch) continue;
    final step = graph.blocks[test.yes.block]!;
    final back = step.end;
    if (back is! Jump ||
        back.edge.block != header.id ||
        graph.incoming[header.id]!.length != 2 ||
        graph.incoming[step.id]!.length != 1 ||
        step.parameters.isNotEmpty) {
      continue;
    }
    final entry = graph.incoming[header.id]!.firstWhere((b) => b != step);
    final ops = graph.ops;
    final loop = _induction(entry.end, header, step, ops);
    if (loop == null || loop.stride != 1) continue;
    final lo = ops[loop.start], hi = ops[loop.stop];
    if (lo is! IntLiteral || hi is! IntLiteral) {
      final update = _maskedUpdate(header, step, back.edge, ops);
      if (update == null) continue;
      if (f.blocks.length == 4 &&
          f.blocks.first == entry &&
          f.blocks[1] == header &&
          f.blocks[2] == step &&
          test.no.block == f.blocks.last.id &&
          _literalIs(lo, 0) &&
          f.parameters.contains(loop.stop)) {
        final grouped = _groupUpdates(
          f,
          ops,
          loop.index,
          loop.stop,
          update.$1,
          addShift,
        );
        if (grouped != null) return grouped;
      }
      _carryRaw(
        changes,
        entry,
        header,
        step,
        back.edge,
        update,
        ValueId(fresh++),
      );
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

BasicBlock<MirOp>? _foldTrips(
  BasicBlock<MirOp> entry,
  BasicBlock<MirOp> header,
  BasicBlock<MirOp> step,
  Map<ValueId, MirOp> ops,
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
  return BasicBlock(
    entry.id,
    entry.parameters,
    [...entry.definitions, ...extra],
    Jump(Edge(edge.block, args)),
    cold: entry.cold,
  );
}

/// Keep the last state, and optionally the sum of the masked states.
/// A prefix has the same affine form as an individual step. Derive
/// each observed prefix independently from the group input.
MirFunction? _groupUpdates(
  MirFunction body,
  Map<ValueId, MirOp> ops,
  int counter,
  ValueId stop,
  int state,
  int addShift,
) {
  final [entry, header, step, exit] = body.blocks;
  final params = header.parameters;
  if (params.length > 3 ||
      counter == state ||
      header.definitions.any((d) => d.$2 is! IntLess && d.$2 is! IntLiteral)) {
    return null;
  }
  final args = (step.end as Jump).edge.arguments;
  final next = args[state];
  final mask = (ops[(ops[next] as IntAnd).right] as IntLiteral).value;
  int? sum;
  if (params.length == 3) {
    sum = 3 - state - counter;
    final add = ops[args[sum]];
    if (add is! IntAdd ||
        !(add.left == params[sum] && add.right == next ||
            add.right == params[sum] && add.left == next)) {
      return null;
    }
  }
  final formula = _formula(
    step,
    ops,
    params[state],
    params[counter],
    next,
    mask,
    sum == null ? null : args[sum],
  );
  if (formula == null || formula.a == 0) return null;
  // (2^k - 1)*x + i is just i - x followed by a shifted add.
  // Carrying the unmasked value then leaves the observation off the
  // recurrence without materializing several larger multipliers.
  final a = formula.a;
  if (sum != null && a > 1 && a & (a + 1) == 0 && a.bitLength <= addShift) {
    return null;
  }
  final group = _GroupUpdates(body, mask, counter, state, sum);
  return group.build(stop, formula, ops);
}

final class _GroupUpdates(
  final MirFunction body,
  final int mask,
  final int counter,
  final int state,
  final int? sum,
) {
  // Every observed prefix needs one independent multiply and add. A
  // final state alone only needs the composed affine update.
  int get width => sum == null ? 16 : 4;
  late int fresh = body.valueLimit;
  ValueId value() => ValueId(fresh++);
  final before = <(ValueId, MirOp)>[], updates = <(ValueId, MirOp)>[];
  final params = <ValueId>[], start = <ValueId>[], back = <ValueId>[];

  ValueId define(List<(ValueId, MirOp)> defs, MirOp op) {
    final id = value();
    defs.add((id, op));
    return id;
  }

  ValueId emit(MirOp op) => define(updates, op);
  ValueId literal(int n) => define(before, IntLiteral(n));

  // Keep the smaller signed representative of the same residue.
  int _low(int n) {
    final half = (mask >> 1) + 1;
    return ((n + half) & mask) - half;
  }

  ValueId _scale(ValueId x, int a) => switch (_low(a)) {
    0 => literal(0),
    1 => x,
    final k => emit(IntMultiply(x, literal(k))),
  };

  ValueId _offset(ValueId x, int c) =>
      c & mask == 0 ? x : emit(IntAdd(x, literal(_low(c))));

  /// For x' = a*x + b*i + c, the first difference d = x' - x
  /// satisfies d' = a*d + b. Its j-step sum is B_j*d + C_j*b
  /// where (A_j, B_j, C_j) composes x' = a*x + i from i = 0.
  /// All identities need only hold modulo mask + 1.
  void _prefixes(_Affine formula, int index, ValueId bits, MirOp? seed) {
    final _Affine(:a, :b, :c) = formula;
    final initial = start[state];
    final d = value();
    params.add(d);
    if (seed case IntLiteral(:final value)) {
      start.add(literal(_low((a - 1) * value + c)));
    } else {
      var delta = define(before, IntMultiply(initial, literal(_low(a - 1))));
      if (c & mask != 0) {
        delta = define(before, IntAdd(delta, literal(_low(c))));
      }
      start.add(delta);
    }
    final step = _Affine(a, 1, 0);
    for (var j = 1; j <= width; j++) {
      final p = _repeatUpdate(step, j);
      final raw = emit(IntAdd(params[state], _scale(d, p.b)));
      final observed = emit(IntAnd(_offset(raw, p.c * b), bits));
      back[index] = emit(IntAdd(back[index], observed));
      if (j == width) {
        back[state] = observed;
        back.add(_offset(_scale(d, p.a), p.b * b));
      }
    }
  }

  void _last(_Affine group, ValueId bits) {
    var result = _scale(params[state], group.a);
    if (group.b & mask != 0) {
      final term = value();
      params.add(term);
      start.add(literal(_low(group.c)));
      result = emit(IntAdd(result, term));
      back.add(_offset(term, group.b * width));
    } else {
      result = _offset(result, group.c);
    }
    back[state] = emit(IntAnd(result, bits));
  }

  MirFunction build(ValueId stop, _Affine formula, Map<ValueId, MirOp> ops) {
    final [entry, header, step, exit] = body.blocks;
    final top = BlockId(body.blockLimit), work = BlockId(top.index + 1);
    before.addAll(entry.definitions);
    start.addAll((entry.end as Jump).edge.arguments);
    params.addAll(start.map((_) => value()));
    back.addAll(params);
    // Masking rounds a positive bound down. A nonpositive bound remains
    // nonpositive. No group can step past the largest signed integer.
    final limit = define(before, IntAnd(stop, literal(-width)));
    final test = value();
    final more = IntLess(params[counter], limit);
    final tail = params.toList();
    final bits = literal(mask);
    if (sum case final index?) {
      _prefixes(formula, index, bits, ops[start[state]]);
    } else {
      _last(_repeatUpdate(formula, width), bits);
    }
    back[counter] = emit(IntAdd(params[counter], literal(width)));
    return body.withBlocks([
      BasicBlock(entry.id, entry.parameters, before, Jump(Edge(top, start))),
      BasicBlock(top, params, [
        (test, more),
      ], Branch(test, Edge(work), Edge(header.id, tail))),
      BasicBlock(work, [], updates, Jump(Edge(top, back))),
      header,
      step,
      exit,
    ]);
  }
}
