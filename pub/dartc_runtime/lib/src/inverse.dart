part of '../dartc_runtime.dart';

const _arc = (library: 'dartc:math', name: 'principalArc');
const _pi = 3.141592653589793;
const _piLow = 1.2246467991473532e-16;

// Each row is a power of two (or zero), atan(a) and its residual.
// Evaluate the alternating series at 1/8, 1/4 and 1/2.
const _angles = _Table('dartc:math.angles', [
  0.0,
  0.0,
  0.0,
  0.125,
  0.12435499454676144,
  -3.1253241424539383e-18,
  0.25,
  0.24497866312686414,
  1.0698755618734451e-17,
  0.5,
  0.4636476090008061,
  2.2698777452961687e-17,
  1.0,
  _pi / 4,
  _piLow / 4,
]);
const _arcCoefficients = _Table('dartc:math.asin', [
  0.16666666666666666,
  0.07500000000000001,
  0.04464285714285491,
  0.03038194444474315,
  0.022372159069960183,
  0.017352765309284954,
  0.013964819214172544,
  0.011552268573915126,
  0.009755275316163535,
  0.008452406065746546,
  0.006869444870499221,
  0.00874110307727393,
  -0.0027168811083041495,
  0.026492027340877928,
  -0.029288652492291928,
  0.03207412686712179,
]);
const _atanCoefficients = _Table('dartc:math.atan', [
  -0.3333333333333333,
  0.1999999999999654,
  -0.14285714283939355,
  0.11111110763789352,
  -0.09090875650784024,
  0.07690553830494057,
  -0.06615397944943685,
  0.05090292930199413,
]);

LirFunction _arcTangent(NumericFunction fn) {
  const two = NumericFunction.arcTangent2;
  final f = WordBuilder(fn.declaration);
  final b = f.block(1);
  final pair = [b.parameters.single, b.number(_bitsOf(1.0))];
  b.end = Return(
    b.add(CallDirect(two.declaration, pair, signature: two.signature)),
  );
  return f.finish(signature: fn.signature);
}

LirFunction _arcService() => _Numbers(_arc, _trigCall, words: 1)._principal();

extension on _Numbers {
  /// Evaluate asin on [0,1/2]. For the outer half of the domain,
  /// acos(t) = 2 asin(sqrt((1-t)/2)). The subtraction is exact and
  /// preserves the distance to either endpoint.
  LirFunction _principal() {
    final [input, cosine] = entry.parameters;
    final t = real(input).absolute;
    final one = literal(1.0), half = literal(0.5);
    final left = negative(input);
    final sign = both(input, word(0x8000000000000000));
    returnIf(earlier(one.bits, t.bits), () => literal(double.nan));
    returnIf(
      equal(t.bits, one.bits),
      () => select(
        cosine,
        select(left, literal(_pi), literal(0.0)),
        real(either(sign, literal(_pi / 2).bits)),
      ),
    );
    final outer = earlier(half.bits, t.bits);
    final reduce = program.block(), evaluate = program.block(3);
    block.end = Branch(
      outer,
      reduce.edge(),
      evaluate.edge([t.bits, (t * t).bits, word(0)]),
    );
    block = reduce;
    final s = half * (one - t);
    final a = s.root, q = a * a;
    final tail = ((s - q) - a.productError(a, q)) / (a + a);
    block.end = Jump(evaluate.edge([a.bits, s.bits, tail.bits]));

    block = evaluate;
    final [root, square, residual] = evaluate.parameters;
    final v = _arcTail(real(square));
    final r = real(residual);
    final c = real(root) * v + (r + r * v);
    final scale = select(outer, literal(2.0), one);
    final opposite = both(cosine, left);
    final direct = both(equal(outer, cosine), not(opposite));
    returnIf(direct, () => real(either(sign, (scale * (real(root) + c)).bits)));

    final across = both(outer, cosine);
    final base = select(across, literal(_pi), literal(_pi / 2));
    final small = select(across, literal(_piLow), literal(_piLow / 2));
    final factor = select(both(not(outer), left), one, -scale);
    final (h, l) = base.leadingSum(factor * real(root));
    final result = h + (l + (small + factor * c));
    return finish(
      real(either(add(SelectI64(cosine, word(0), sign)), result.bits)),
    );
  }

  /// Interpolate (asin(sqrt(s))/sqrt(s)-1)/s on [0,1/4] at the roots
  /// of T16 using the series coefficients C(2n,n)/(4^n(2n+1)). The
  /// coefficients decrease, bounding the interpolation error by
  /// 2*(1/16)^16*C(34,17)/(4^17*35*(3/4)^17) before rounding.
  _Real _arcTail(_Real s) => s * s.balanced(_arcCoefficients);

  LirFunction _direction() {
    final [u, v] = entry.parameters;
    final a = real(u).absolute, b = real(v).absolute;
    final inf = literal(double.infinity).bits;
    returnIf(
      either(earlier(inf, a.bits), earlier(inf, b.bits)),
      () => literal(double.nan),
    );
    final left = negative(v);
    final sign = both(u, word(0x8000000000000000));
    returnIf(
      not(a.bits),
      () =>
          real(either(sign, add(SelectI64(left, literal(_pi).bits, word(0))))),
    );

    final swap = earlier(b.bits, a.bits);
    final y = select(swap, b, a), x = select(swap, a, b);
    final (h, l) = _acute(y, x);
    returnIf(not(either(swap, left)), () => real(either(sign, (h + l).bits)));
    final base = select(swap, literal(_pi / 2), literal(_pi));
    final low = select(swap, literal(_piLow / 2), literal(_piLow));
    final minus = add(XorI64(left, swap));
    final (s, e) = base.leadingSum(select(minus, -h, h));
    final angle = s + (e + (select(minus, -l, l) + low));
    return finish(real(either(sign, angle.bits)));
  }

  /// Fold y/x onto an axis at 0, 1/8, 1/4, 1/2 or 1. Rounding the
  /// difference between the encodings to units of 2^52 keeps y/x
  /// within a factor 3/2 of any nonzero axis. In each exponent bin the
  /// significands differ by at most 1/2 after adjusting for the carry.
  (_Real, _Real) _acute(_Real y, _Real x) {
    final unequal = program.block(), small = program.block();
    final compute = program.block(), done = program.block(2);
    block.end = Branch(
      equal(x.bits, y.bits),
      done.edge([literal(_pi / 4).bits, literal(_piLow / 4).bits]),
      unequal.edge(),
    );
    block = unequal;
    // A gap of 31 exponents implies y/x < 2^-30. The cubic term
    // changes the ratio by less than 2^-60 of its magnitude.
    final gap = add(SubI64(x.bits, y.bits));
    final extreme = either(
      not(y.bits),
      equal(x.bits, literal(double.infinity).bits),
    );
    block.end = Branch(
      either(extreme, not(earlier(gap, word(31 << 52)))),
      small.edge(),
      compute.edge(),
    );
    block = small;
    block.end = Jump(done.edge([(y / x).bits, word(0)]));
    block = compute;
    // Scale subnormals together before setting the larger exponent
    // to zero. Neither product can overflow on this edge.
    final factor = select(
      earlier(y.bits, word(1 << 52)),
      scale(word(1087)),
      literal(1.0),
    );
    final a = (x * factor).bits, b = (y * factor).bits;
    final delta = add(SubI64(a, b));
    final xs = real(either(fraction(a), word(1023 << 52)));
    final ys = real(add(SubI64(xs.bits, delta)));
    final units = exponent(block.offset(delta, 1 << 51));
    final index = add(
      SelectI64(earlier(units, word(4)), add(SubI64(word(4), units)), word(0)),
    );
    final at = add(
      AddI64(add(DataAddress(_angles.symbol)), add(MulI64(index, word(24)))),
    );
    _Real read(int offset) => real(add(LoadF64(at, offset)));
    final (z, error) = _difference(ys, xs, read(0));
    final (h, l) = read(8).leadingSum(z);
    block.end = Jump(
      done.edge([h.bits, (l + _seriesTail(z, read(16), error)).bits]),
    );
    block = done;
    return (real(done.parameters.first), real(done.parameters.last));
  }

  /// tan(atan(y/x) - atan(a)). Only one division is needed. Multiplying
  /// by a power of two and subtracting numbers within a factor of two
  /// are exact. x >= a*y, so the denominator residual is exact too.
  (_Real, _Real) _difference(_Real y, _Real x, _Real a) {
    final n = y - a * x, ay = a * y;
    final d = x + ay, dl = ay - (d - x);
    final inverse = literal(1.0) / d;
    final z = n * inverse, p = z * d;
    return (z, ((n - p) - z.productError(d, p) - z * dl) * inverse);
  }

  /// |z| <= 1/5. Interpolate (atan(z)-z)/z^3 in s=z^2 at the roots of
  /// T8 on [0,.041]. The integral -∫ u²/(1+s*u²) du from zero to one
  /// bounds the eighth derivative divided by 8! by 1/19. The absolute
  /// interpolation error before rounding is at most 2*(.041/4)^8/19.
  _Real _seriesTail(_Real z, _Real low, _Real error) {
    final one = literal(1.0);
    final s = z * z;
    final p = s.balanced(_atanCoefficients);
    return z * s * p + (low + error * (one - s * (one - s)));
  }
}
