part of '../dartc_optimize.dart';

/// Predicates on binary64 results. Nonnegative includes both signed zeros.
/// Every predicate rejects NaN.
enum _Domain() {
  number,
  nonnegative,
  atLeastOne,
  finite,
  unit,
  nonnegativeUnit,
  quarterTurn,
  nonnegativeTangent,
}

// These functions produce an angle between -pi and pi, or NaN. The
// same bound holds for sine and cosine. Never infer it for a parameter.
bool _withinHalfTurn(MirOp? source) =>
    source is NumericCall &&
    switch (source.function) {
      .arcSine ||
      .arcCosine ||
      .arcTangent ||
      .arcTangent2 ||
      .sine ||
      .cosine => true,
      _ => false,
    };

_Domain? _preimage(_Domain test, MirOp op, Map<ValueId, MirOp> ops) {
  if (op is DoubleSqrt) {
    return test == .number || test == .nonnegative ? .nonnegative : null;
  }
  if (op is! NumericCall || op.arguments.length != 1) return null;
  late final bounded = _withinHalfTurn(ops[op.arguments.single]);
  return switch ((test, op.function)) {
    (.number, .arcTangent || .exponential) => .number,
    (.number, .logarithm) => .nonnegative,
    (.number, .cosine || .sine || .tangent) => .finite,
    (.number, .arcSine || .arcCosine) => .unit,
    (.nonnegative, .arcTangent) => .nonnegative,
    (.nonnegative, .exponential) => .number,
    (.nonnegative, .logarithm) => .atLeastOne,
    (.nonnegative, .arcSine) => .nonnegativeUnit,
    (.nonnegative, .arcCosine) => .unit,
    (.nonnegative, .sine) when bounded => .nonnegative,
    (.nonnegative, .cosine) when bounded => .quarterTurn,
    (.nonnegative, .tangent) when bounded => .nonnegativeTangent,
    _ => null,
  };
}

/// x == x tests membership in the domain of an operation. Walk backwards
/// through pure unary producers, stopping at a shared value or block
/// parameter. Each step removes a definition, never an argument evaluation.
MirFunction _domains(MirFunction body) {
  late final ops = body.indexDefinitions();
  late final uses = _useCounts(body);
  late var next = body.valueLimit;
  final changes = <ValueId, List<(ValueId, MirOp)>>{};
  for (final b in body.blocks) {
    for (final (id, op) in b.definitions) {
      if (op is! DoubleEquals || op.left != op.right) continue;
      var x = op.left, test = _Domain.number;
      while (uses[x] == (x == op.left ? 2 : 1)) {
        final source = ops[x];
        if (source == null) break;
        final arg = _preimage(test, source, ops);
        if (arg == null) break;
        changes[x] = const [];
        test = arg;
        x = mirInputs(source).single;
      }
      if (x == op.left) continue;
      final defs = changes[id] = [];
      ValueId add(MirOp op) {
        final v = ValueId(next++);
        defs.add((v, op));
        return v;
      }

      defs.add((id, _inDomain(test, x, add)));
    }
  }
  return changes.isEmpty ? body : _substitute(body, changes, next);
}

MirOp _inDomain(_Domain test, ValueId x, ValueId Function(MirOp) add) {
  const inf = 0x7ff0000000000000,
      sign = 0x8000000000000000,
      one = 0x3ff0000000000000;
  ValueId word(int n) => add(IntLiteral(n));
  if (test == .number) return DoubleEquals(x, x);
  // The nearest binary64 values to pi/2 and pi are both rounded down.
  // No binary64 argument lies between either pair.
  const quarter = 0x3ff921fb54442d18, half = 0x400921fb54442d18;
  if (test == .finite || test == .unit || test == .quarterTurn) {
    final magnitude = add(IntAnd(x, word(0x7fffffffffffffff)));
    return IntLess(
      magnitude,
      word(test == .finite ? inf : (test == .unit ? one : quarter) + 1),
    );
  }
  // Rotate an inclusive interval of bit patterns to the bottom of
  // the signed word range. All unions below are disjoint.
  MirOp interval(int lo, int hi) =>
      IntLess(add(IntAdd(x, word(sign - lo))), word(sign + (hi - lo) + 1));
  if (test == .atLeastOne) return interval(one, inf);
  final negativeZero = add(WordEquals(x, word(sign)));
  // On [-pi,pi], tangent is nonnegative on [0,pi/2) and
  // [-pi,-pi/2). Account for negative zero separately.
  if (test == .nonnegativeTangent) {
    final a = add(interval(0, quarter)),
        b = add(interval(sign + quarter + 1, sign + half));
    return IntAdd(add(IntAdd(a, b)), negativeZero);
  }
  final hi = test == .nonnegativeUnit ? one : inf;
  return IntAdd(add(interval(0, hi)), negativeZero);
}
