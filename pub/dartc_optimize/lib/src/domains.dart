part of '../dartc_optimize.dart';

/// Predicates on binary64 results. Nonnegative includes both signed zeros.
/// Every predicate rejects NaN.
enum _Domain() {
  number,
  nonnegative,
  atLeastOne,
  aboveOne,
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
  if (op is! NumericCall) return null;
  late final bounded = _withinHalfTurn(ops[op.arguments.single]);
  return switch ((test, op.function)) {
    (.number, .arcTangent || .exponential) => .number,
    (.number, .logarithm) => .nonnegative,
    (.number || .unit, .cosine || .sine) => .finite,
    (.number, .tangent) => .finite,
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

const _inf = 0x7ff0000000000000,
    _sign = 0x8000000000000000,
    _one = 0x3ff0000000000000;

// Bounds here describe only ordered results. NaN remains possible.
bool _nonnegativeIfOrdered(MirOp? source) => switch (source) {
  IntLiteral(:final value) => value >= 0 || value == _sign,
  DoubleSqrt() => true,
  NumericCall(:final function) =>
    function == .modulo || function == .exponential || function == .arcCosine,
  _ => false,
};

/// x == x tests membership in the domain of an operation. Walk backwards
/// through pure numeric producers, stopping at a shared value or block
/// parameter. Each step removes a definition, never an argument evaluation.
MirFunction _domains(MirFunction body) {
  late final ops = body.indexDefinitions();
  late final uses = _useCounts(body);
  late var next = body.valueLimit;
  final changes = <ValueId, List<(ValueId, MirOp)>>{};
  for (final b in body.blocks) {
    for (final (id, op) in b.definitions) {
      if (op is! DoubleEquals || op.left != op.right) continue;
      final defs = <(ValueId, MirOp)>[];
      ValueId add(MirOp op) {
        final v = ValueId(next++);
        defs.add((v, op));
        return v;
      }

      bool unshared(ValueId arg) => uses[arg] == (arg == op.left ? 2 : 1);
      bool consume(ValueId arg) {
        if (!unshared(arg)) return false;
        changes[arg] = const [];
        return true;
      }

      final query = _Projection(ops, consume, add);
      final (test, x) = query.walk(op.left);
      MirOp? result;
      if (ops[x]
          case NumericCall(:final function, arguments: [final u, final v])
          when unshared(x)) {
        result = query.project(test, function, u, v);
        if (result != null) changes[x] = const [];
      }
      if (result == null && x == op.left) continue;
      defs.add((id, result ?? _inDomain(test, x, add)));
      changes[id] = defs;
    }
  }
  return changes.isEmpty ? body : _substitute(body, changes, next);
}

final class _Projection(
  final Map<ValueId, MirOp> ops,
  final bool Function(ValueId) consume,
  final ValueId Function(MirOp) add,
) {
  (_Domain, ValueId) walk(ValueId x) {
    var test = _Domain.number;
    while (true) {
      final source = ops[x];
      if (source == null) break;
      final arg = _preimage(test, source, ops);
      if (arg == null || !consume(x)) break;
      test = arg;
      x = mirInputs(source).single;
    }
    return (test, x);
  }

  // A null predicate is always true. Even the rounded conversion
  // of the largest signed integer is finite.
  MirOp? ordered(ValueId v) {
    final (test, x) = walk(v);
    if ((test == .finite || test == .number) && ops[x] is IntToDouble) {
      consume(x);
      return null;
    }
    return _inDomain(test, x, add);
  }

  MirOp both(MirOp? a, MirOp? b) =>
      a == null || b == null ? a ?? b ?? IntLiteral(1) : IntAnd(add(a), add(b));

  MirOp? project(_Domain test, NumericFunction fn, ValueId x, ValueId y) =>
      switch ((test, fn)) {
        (.atLeastOne, .power) => power(x, y),
        (.number, .arcTangent2) => both(ordered(x), ordered(y)),
        (.nonnegative || .nonnegativeTangent, .arcTangent2) => direction(x, y),
        _ => null,
      };

  // Raising a nonnegative base to an exponent >= 1 cannot move it
  // across 1. Even the predecessor of 1 is a full step below it.
  // The unit base is special even when the exponent is NaN.
  MirOp? power(ValueId x, ValueId y) {
    if (!_nonnegativeIfOrdered(ops[x])) return null;
    final exponent = ops[y];
    if (exponent is IntLiteral &&
        exponent.value >= _one &&
        exponent.value <= _inf) {
      return _inDomain(.atLeastOne, x, add);
    }
    if (exponent is! NumericCall || exponent.function != .exponential) {
      return null;
    }
    final input = exponent.arguments.single;
    if (!_nonnegativeIfOrdered(ops[input])) return null;
    if (consume(y)) y = input;
    final unit = add(WordEquals(x, add(IntLiteral(_one))));
    final greater = add(_inDomain(.aboveOne, x, add));
    return IntAdd(unit, add(IntAnd(greater, add(DoubleEquals(y, y)))));
  }

  // For a nonzero integer x converted to binary64, 1 <= |x| <= 2^63.
  // The nearest multiple k*pi to 2*|x| has k < 2^63. Take coprime
  // p = 262452630335382199398, q = 83541266890691994833 with
  // |q*pi-p| < 2^-66. Then |2*|x|*q-k*p| >= 1, so the distance
  // from |x| to k*pi/2 exceeds 2^-69. Neither sine nor cosine can
  // reach a subnormal there. At zero both results are exact.
  bool excludesNegativeLeast(ValueId x) {
    final source = ops[x];
    return switch (source) {
      IntLiteral(:final value) => value != _sign + 1,
      IntToDouble() => true,
      NumericCall(function: .sine || .cosine, :final arguments) =>
        ops[arguments.single] is IntToDouble,
      _ => _nonnegativeIfOrdered(source),
    };
  }

  // In the closed right half-plane the rounded angle lies between
  // the adjacent inner endpoints at +/-pi/2. Its tangent has the same
  // sign. A horizontal -0 would allow atan2(+0, -0) to return pi.
  // For 0 <= b < 4, a negative nonzero a can round to angle -0 only
  // for -minPositive divided by b >= 2, including the tie to even.
  MirOp? direction(ValueId a, ValueId b) {
    const four = 0x4010000000000000, two = 0x4000000000000000;
    final right = switch (ops[b]) {
      IntLiteral(:final value) => value >= 0 && value < four,
      NumericCall(function: .arcCosine) => true,
      NumericCall(function: .modulo, :final arguments) =>
        switch (ops[arguments.last]) {
          IntLiteral(:final value) => value & 0x7fffffffffffffff < four,
          _ => false,
        },
      _ => false,
    };
    if (!right) return null;
    var test = _Domain.nonnegative;
    // asin preserves signed zeros, sign and both smallest subnormals.
    if (ops[a] case NumericCall(function: .arcSine, :final arguments)
        when consume(a)) {
      a = arguments.single;
      test = .nonnegativeUnit;
    }
    final upper = _inDomain(test, a, add);
    if (excludesNegativeLeast(a)) return both(upper, ordered(b));
    final tiny = add(WordEquals(a, add(IntLiteral(_sign + 1))));
    final large = add(IntLess(add(IntLiteral(two - 1)), b));
    final rounded = add(IntAnd(tiny, large));
    return IntAnd(add(DoubleEquals(b, b)), add(IntAdd(add(upper), rounded)));
  }
}

MirOp _inDomain(_Domain test, ValueId x, ValueId Function(MirOp) add) {
  ValueId word(int n) => add(IntLiteral(n));
  if (test == .number) return DoubleEquals(x, x);
  // The nearest binary64 values to pi/2 and pi are both rounded down.
  // No binary64 argument lies between either pair.
  const quarter = 0x3ff921fb54442d18, half = 0x400921fb54442d18;
  if (test == .finite || test == .unit || test == .quarterTurn) {
    final magnitude = add(IntAnd(x, word(0x7fffffffffffffff)));
    return IntLess(
      magnitude,
      word(test == .finite ? _inf : (test == .unit ? _one : quarter) + 1),
    );
  }
  // Rotate an inclusive interval of bit patterns to the bottom of
  // the signed word range. All unions below are disjoint.
  MirOp interval(int lo, int hi) =>
      IntLess(add(IntAdd(x, word(_sign - lo))), word(_sign + (hi - lo) + 1));
  if (test == .atLeastOne) return interval(_one, _inf);
  if (test == .aboveOne) return interval(_one + 1, _inf);
  final negativeZero = add(WordEquals(x, word(_sign)));
  // On [-pi,pi], tangent is nonnegative on [0,pi/2) and
  // [-pi,-pi/2). Account for negative zero separately.
  if (test == .nonnegativeTangent) {
    final a = add(interval(0, quarter)),
        b = add(interval(_sign + quarter + 1, _sign + half));
    return IntAdd(add(IntAdd(a, b)), negativeZero);
  }
  final hi = test == .nonnegativeUnit ? _one : _inf;
  return IntAdd(add(interval(0, hi)), negativeZero);
}
