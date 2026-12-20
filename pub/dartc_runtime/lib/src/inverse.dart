part of '../dartc_runtime.dart';

const _arc = (library: 'dartc:math', name: 'principalArc');
const _pi = 3.141592653589793;
const _piLow = 1.2246467991473532e-16;

// Evaluate atan(a) at 0, 1/8, 1/4, 1/2 and 1 by the alternating
// series and pi/4. Truncate its high part and each quadrant offset
// to 48 significant bits. Their sum is exact (lowest bit 2^-51).
const _angles = _Table('dartc:math.angles', [
  0,
  0,
  0,
  0.125,
  0.12435499454676124,
  1.9116370516694847e-16,
  0.25,
  0.24497866312686334,
  8.156104484719729e-16,
  0.5,
  0.46364760900080526,
  8.553660459218291e-16,
  1,
  0.7853981633974456,
  2.6951514290790595e-15,
]);
const _offsets = _Table('dartc:math.offsets', [
  0,
  0,
  -1.5707963267948912,
  -5.390302858158119e-15,
  -3.1415926535897825,
  -1.0780605716316238e-14,
  1.5707963267948912,
  5.390302858158119e-15,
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
    final outer = earlier(half.bits, t.bits);
    // The outer interval contributes twice the reduced angle. Use the
    // same four offsets as atan2. The low index bit selects a quarter
    // turn, the high bit the negative half of the cosine domain.
    final index = add(
      AddI64(
        add(XorI64(outer, cosine)),
        add(ShiftLeftI64(both(cosine, left), word(1))),
      ),
    );
    final (base, low) = _offset(index);
    final reduce = program.block(), evaluate = program.block(3);
    block.end = Branch(
      outer,
      reduce.edge(),
      evaluate.edge([t.bits, (t * t).bits, word(0)]),
    );
    block = reduce;
    final s = half * (one - t);
    final a = s.root, q = a * a;
    // 2*(sqrt(s)-a) has first order term (s-a²)/a. At the
    // endpoints a and its correction are both exactly zero.
    final divisor = select(equal(t.bits, one.bits), one, a);
    final tail = ((s - q) - a.productError(a, q)) / divisor;
    block.end = Jump(evaluate.edge([(a + a).bits, s.bits, tail.bits]));

    block = evaluate;
    final [root, square, residual] = evaluate.parameters;
    final v = _arcTail(real(square)), r = real(residual);
    final c = r.plusProduct(r, v).plusProduct(real(root), v);
    final (h, l) = base.leadingSum(real(root));
    final result = h + (l + (low + c));
    return finish(
      real(either(add(SelectI64(cosine, word(0), sign)), result.absolute.bits)),
    );
  }

  /// Interpolate (asin(sqrt(s))/sqrt(s)-1)/s on [0,1/4] at the roots
  /// of T16 using the series coefficients C(2n,n)/(4^n(2n+1)). The
  /// coefficients decrease, bounding the interpolation error by
  /// 2*(1/16)^16*C(34,17)/(4^17*35*(3/4)^17) before rounding.
  _Real _arcTail(_Real s) => s * s.balanced(_arcCoefficients);

  (_Real, _Real) _offset(ValueId index) {
    final at = add(
      AddI64(
        add(DataAddress(_offsets.symbol)),
        add(ShiftLeftI64(index, word(4))),
      ),
    );
    return (real(add(LoadF64(at))), real(add(LoadF64(at, 8))));
  }

  LirFunction _direction() {
    final [u, v] = entry.parameters;
    final a = real(u).absolute, b = real(v).absolute;
    final swap = earlier(b.bits, a.bits);
    final x = select(swap, a, b), y = select(swap, b, a);
    final inf = literal(double.infinity).bits;
    returnIf(earlier(inf, x.bits), () => literal(double.nan));
    final left = negative(v);
    final sign = both(u, word(0x8000000000000000));
    returnIf(
      not(a.bits),
      () =>
          real(either(sign, add(SelectI64(left, literal(_pi).bits, word(0))))),
    );

    // A signed offset folds all four quadrants onto the same addition:
    // |theta| = |atan(y/x) + [0,-pi/2,-pi,pi/2][swap+2*left]|.
    final index = add(AddI64(swap, add(ShiftLeftI64(left, word(1)))));
    final (base, low) = _offset(index);
    _Real oriented(_Real t) => real(either(sign, t.absolute.bits));
    final gap = add(SubI64(x.bits, y.bits));
    // With a gap of 31 exponent units the cubic term is less than
    // 2^-60 of y/x. Equal infinities reduce to the pair (1,1) below.
    final tiny = not(earlier(gap, word(31 << 52)));
    final axis = either(
      not(y.bits),
      both(equal(x.bits, inf), not(equal(x.bits, y.bits))),
    );
    returnIf(either(tiny, axis), () => oriented(base + (low + y / x)));
    final (xs, ys, delta) = _normalized(x, y, gap);
    return finish(oriented(_acute(ys, xs, delta, base, low)));
  }

  /// Scale a subnormal pair together before normalizing. In the ordinary
  /// case changing the larger exponent to zero preserves the gap.
  (_Real, _Real, ValueId) _normalized(_Real x, _Real y, ValueId gap) {
    final adjust = program.block(), done = program.block(2);
    block.end = Branch(
      earlier(y.bits, word(1 << 52)),
      adjust.edge(),
      done.edge([x.bits, gap]),
    );
    block = adjust;
    final scale = literal(18446744073709551616.0);
    final a = (x * scale).bits, b = (y * scale).bits;
    block.end = Jump(done.edge([a, add(SubI64(a, b))]));
    block = done;
    final [w, delta] = done.parameters;
    final xs = real(either(fraction(w), word(1023 << 52)));
    return (xs, real(add(SubI64(xs.bits, delta))), delta);
  }

  /// Fold y/x onto an axis at 0, 1/8, 1/4, 1/2 or 1. Rounding the
  /// encoding gap to units of 2^52 keeps y/x within a factor of 3/2
  /// of any nonzero axis.
  _Real _acute(_Real y, _Real x, ValueId delta, _Real base, _Real low) {
    final units = exponent(block.offset(delta, 1 << 51));
    final index = add(
      SelectI64(earlier(units, word(4)), add(SubI64(word(4), units)), word(0)),
    );
    final at = add(
      AddI64(add(DataAddress(_angles.symbol)), add(MulI64(index, word(24)))),
    );
    _Real read(int offset) => real(add(LoadF64(at, offset)));
    final axis = read(0), head = read(8), tail = read(16);
    final (z, error) = _difference(y, x, axis);
    final (h, l) = (base + head).leadingSum(z);
    return h + (l + _seriesTail(z, low + tail, error));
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
