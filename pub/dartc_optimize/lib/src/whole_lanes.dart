part of '../dartc_optimize.dart';

/// Passes sixteen bytes to a block as one value where it joins them from two
/// parameters and some way there has just taken them apart. A loop that computes
/// on such a value would else do both on every trip.
MirFunction _passWhole(MirFunction body) {
  final whole = _wholeLanes(body);
  if (whole.isEmpty) return body;
  final blocks = body.blockTable, uppers = {...whole.values};
  var next = body.valueLimit;
  return body.withBlocks([
    for (final b in body.blocks)
      () {
        final halves = <(ValueId, MirOp)>[], joins = <(ValueId, MirOp)>[];
        final parameters = <ValueId>[];
        for (final p in b.parameters) {
          if (uppers.contains(p)) continue;
          final upper = whole[p], lanes = upper == null ? p : ValueId(next++);
          parameters.add(lanes);
          if (upper == null) continue;
          halves
            ..add((p, HalfOf(lanes, 0)))
            ..add((upper, HalfOf(lanes, 1)));
        }
        final end = b.end.mapEdges((e) {
          final targets = blocks[e.block]!.parameters;
          final arguments = <ValueId>[];
          for (final (i, p) in targets.indexed) {
            if (uppers.contains(p)) continue;
            var value = e.arguments[i];
            if (whole[p] case final upper?) {
              final other = e.arguments[targets.indexOf(upper)];
              joins.add((ValueId(next), JoinedHalves(value, other)));
              value = ValueId(next++);
            }
            arguments.add(value);
          }
          return Edge(e.block, arguments);
        });
        return b.changed(
          parameters: parameters,
          definitions: [...halves, ...b.definitions, ...joins],
          end: end,
        );
      }(),
  ]);
}

/// The parameters of [body] that are the lower half of a value which is whole
/// on some way to them, each with the one for the upper half. A block joins the
/// two, or passes them to one that does.
Map<ValueId, ValueId> _wholeLanes(MirFunction body) {
  final joined = [
    for (final b in body.blocks)
      for (final (_, op) in b.definitions)
        if (op case JoinedHalves(:final left, :final right)) (left, right),
  ];
  if (joined.isEmpty) return const {};
  final ops = body.operations, arguments = body.arguments;
  final homes = {
    for (final b in body.blocks.skip(1))
      // What a call that throws leads to takes no more than the call gives.
      if (body.incoming[b.id]!.every((way) => way.end is! Catch))
        for (final p in b.parameters) p: b.id,
  };
  final uppers = <ValueId, ValueId>{}, whole = <ValueId, ValueId>{};
  final taken = <ValueId>{};
  while (joined.isNotEmpty) {
    final (low, high) = joined.removeLast();
    final home = homes[low];
    if (low == high || home == null || home != homes[high]) continue;
    if (taken.contains(low) || taken.contains(high)) continue;
    taken.addAll([low, high]);
    uppers[low] = high;
    for (final (i, v) in arguments[low]!.indexed) {
      joined.add((v, arguments[high]![i]));
    }
  }
  bool isWhole(ValueId low, ValueId high) {
    final a = ops[low], b = ops[high];
    return a is HalfOf && b is HalfOf
        ? a.lanes == b.lanes && a.index < b.index
        : whole[low] == high || _summed(ops, a, b) != null;
  }

  for (var known = -1; known != whole.length;) {
    known = whole.length;
    uppers.forEach((low, high) {
      for (final (i, v) in arguments[low]!.indexed) {
        if (isWhole(v, arguments[high]![i])) whole[low] = high;
      }
    });
  }
  return whole;
}

/// The value whose halves are summed, one in [lower] and one in [upper], with
/// what each is summed with. Adding that to all of it at once keeps it whole.
({ValueId lanes, ValueId low, ValueId high})? _summed(
  ValueTable<MirOp> ops,
  MirOp? lower,
  MirOp? upper,
) {
  if (lower is! IntXor || upper is! IntXor) return null;
  final IntXor(left: a, right: b) = lower;
  final IntXor(left: c, right: d) = upper;
  for (final (x, low) in [(a, b), (b, a)]) {
    for (final (y, high) in [(c, d), (d, c)]) {
      if ((ops[x], ops[y])
          case (
            HalfOf(:final lanes, index: 0),
            HalfOf(lanes: final other, index: 1),
          )
          when lanes == other) {
        return (lanes: lanes, low: low, high: high);
      }
    }
  }
  return null;
}
