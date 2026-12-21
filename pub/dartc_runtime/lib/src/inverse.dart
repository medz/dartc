part of '../dartc_runtime.dart';

const _pi = 3.141592653589793;
const _piLow = 1.2246467991473532e-16;

// Interpolate (asin(sqrt(s))/sqrt(s)-1)/s on [0,1/4] at the roots of
// T13 using the series coefficients C(2n,n)/(4^n(2n+1)). The
// coefficients decrease, bounding the interpolation error by
// 2*(1/16)^13*C(28,14)/(4^14*29*(3/4)^14) before rounding.
const _arcCoefficients = _Table('dartc:math.asin', [
  0.16666666666666669,
  0.07499999999998433,
  0.04464285714635543,
  0.030381944138531247,
  0.02237217294214989,
  0.017352392720869973,
  0.013971212973552933,
  0.011479177415184906,
  0.01032281435018578,
  0.005457506718640358,
  0.01740087944269402,
  -0.014851887071247204,
  0.028757851367421566,
]);

// Interpolate (atan(z)-z)/z^3 in s=z^2 at the roots of T8 on [0,.041].
// The integral -∫ u²/(1+s*u²) du from zero to one bounds the eighth
// derivative divided by 8! by 1/19. The absolute interpolation error
// before rounding is at most 2*(.041/4)^8/19.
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

// Directions (c, s) with tangent 0, 1/8, 1/4, 1/2, 1, 2, 4, 8 and
// infinity, each followed by its reflection to negative c. A row holds
// c, -s and the angle in two terms, from the alternating series after
// halving the angle and from pi. One nonzero term of c and s is a power
// of two and the other is one or zero.
const _directions = _Table('dartc:math.directions', [
  ...[1, 0, 0, 0],
  ...[-1, 0, 3.141592653589793, 1.2246467991473532e-16],
  ...[1, -0.125, 0.12435499454676144, -3.1253241424539383e-18],
  ...[-1, -0.125, 3.017237659043032, -6.869902525221314e-17],
  ...[1, -0.25, 0.24497866312686414, 1.0698755618734451e-17],
  ...[-1, -0.25, 2.896613990462929, 1.950326511428876e-16],
  ...[1, -0.5, 0.4636476090008061, 2.2698777452961687e-17],
  ...[-1, -0.5, 2.677945044588987, 1.5527705369303147e-16],
  ...[1, -1, 0.7853981633974483, 3.061616997868383e-17],
  ...[-1, -1, 2.356194490192345, 9.184850993605148e-17],
  ...[1, -2, 1.1071487177940904, 9.40447137356638e-17],
  ...[-1, -2, 2.0344439357957027, 2.841996617907152e-17],
  ...[1, -4, 1.3258176636680326, -8.824429373951136e-17],
  ...[-1, -4, 1.8157749899217608, -1.133563127078463e-17],
  ...[1, -8, 1.446441332248135, 9.211323971545052e-17],
  ...[-1, -8, 1.695151321341658, 3.0351440199284805e-17],
  ...[0, -1, 1.5707963267948966, 6.123233995736766e-17],
  ...[0, -1, 1.5707963267948966, 6.123233995736766e-17],
]);

// The multiple of pi/2 in two terms, and the factor of the reduced angle:
// none for asin on [0,1/2] and acos right of it, pi for acos left of -1/2
// and pi/2 for the others.
const _reflections = _Table('dartc:math.reflections', [
  ...[0, 0, 1, 0],
  ...[_pi, _piLow, -1, 0],
  ...[_pi / 2, _piLow / 2, -1, 0],
]);

extension on _Numbers {
  /// asin(x) = x + x*tail(x²) on [-1/2,1/2]. Outside it,
  /// acos(t) = 2 asin(sqrt((1-t)/2)). The subtraction is exact and
  /// preserves the distance to either endpoint. The sine is odd, so its
  /// magnitude receives the sign last, which also preserves -0.
  LirFunction _reducedArc({required bool cosine}) {
    final input = entry.parameters.single, x = real(input);
    final t = x.absolute, half = literal(0.5);
    final sign = both(input, word(0x8000000000000000));
    final outside = program.block(), inside = program.block();
    final evaluate = program.block(4);
    block.end = Branch(
      earlier(half.bits, t.bits),
      outside.edge(),
      inside.edge(),
    );
    block = inside;
    final near = cosine ? x : t;
    block.end = Jump(
      evaluate.edge([
        near.bits,
        (near * near).bits,
        word(0),
        word(cosine ? 64 : 0),
      ]),
    );
    block = outside;
    final (a, s, rest) = _chord(
      t,
      () => cosine
          ? select(negative(input), literal(_pi), literal(0.0))
          : real(either(literal(_pi / 2).bits, sign)),
    );
    final far = cosine
        ? add(ShiftLeftI64(add(ShiftRightI64(input, 63)), word(5)))
        : word(64);
    block.end = Jump(evaluate.edge([a.bits, s.bits, rest.bits, far]));

    block = evaluate;
    final [root, square, residual, offset] = evaluate.parameters;
    final row = add(AddI64(add(DataAddress(_reflections.symbol)), offset));
    _Real read(int i) => real(add(LoadF64(row, 8 * i)));
    final q = real(square), v = q * q.balanced(_arcCoefficients);
    final whole = read(0), low = read(1), factor = read(2);
    final (h, l) = whole.leadingSum(factor * real(root));
    final change = real(residual).plusProduct(real(root), v);
    final angle = h + (l + low.plusProduct(factor, change));
    return finish(cosine ? angle : real(either(angle.bits, sign)));
  }

  /// The root 2*sqrt((1-t)/2), the square of its half and the correction
  /// of its rounding for 1/2 < t < 1. [end] answers for t = 1.
  (_Real, _Real, _Real) _chord(_Real t, _Real Function() end) {
    final one = literal(1.0);
    returnIf(not(earlier(t.bits, one.bits)), () {
      final answer = end();
      return select(equal(t.bits, one.bits), answer, literal(double.nan));
    });
    final s = literal(0.5) * (one - t);
    final a = s.root;
    // 2*(sqrt(s)-a) has first order term (s-a²)/a.
    return (a + a, s, s.minusProduct(a, a) / a);
  }

  LirFunction _tangentArc() {
    final input = entry.parameters.single;
    final y = real(input).absolute;
    final infinity = literal(double.infinity).bits;
    returnIf(not(earlier(y.bits, infinity)), () {
      final quarter = either(
        both(input, word(0x8000000000000000)),
        literal(_pi / 2).bits,
      );
      return select(equal(y.bits, infinity), real(quarter), real(input));
    });
    final gap = add(SubI64(y.bits, literal(1.0).bits));
    return finish(_direction(input, y, null, gap));
  }

  LirFunction _fullArc() {
    final [u, v] = entry.parameters;
    final a = real(u).absolute, b = real(v).absolute;
    // With both exponents in [768, 1280) no product or quotient below
    // leaves the normal range.
    final low = word(768 << 52);
    final near = earlier(
      either(add(SubI64(a.bits, low)), add(SubI64(b.bits, low))),
      word(512 << 52),
    );
    final outside = program.block()..cold = true, compute = program.block(2);
    block.end = Branch(near, compute.edge([a.bits, v]), outside.edge());
    block = outside;
    _rescale(u, v, a, b, compute);
    block = compute;
    final y = real(compute.parameters.first), x = compute.parameters.last;
    final gap = add(SubI64(y.bits, real(x).absolute.bits));
    return finish(_direction(u, y, x, gap));
  }

  /// Settle the exceptional pairs and those whose angle is an axis or
  /// the plain quotient. Move the others into the middle of the range.
  void _rescale(ValueId u, ValueId v, _Real a, _Real b, WordBlock compute) {
    final infinity = literal(double.infinity).bits;
    returnIf(
      either(earlier(infinity, a.bits), earlier(infinity, b.bits)),
      () => literal(double.nan),
    );
    final sign = both(u, word(0x8000000000000000));
    final left = negative(v);
    final whole = literal(_pi).bits, quarter = literal(_pi / 2).bits;
    // Beside an infinity a finite number counts as zero.
    final one = literal(1.0).bits;
    final (high, wide) = (equal(a.bits, infinity), equal(b.bits, infinity));
    final y = add(SelectI64(high, one, add(SelectI64(wide, word(0), a.bits))));
    final x = add(SelectI64(wide, one, add(SelectI64(high, word(0), b.bits))));
    // Subnormal numbers gain an ordinary exponent. No other pair needs
    // it, and its factor then only shortens an already decisive gap.
    final up = literal(18014398509481984.0);
    final small = both(earlier(y, word(64 << 52)), earlier(x, word(64 << 52)));
    final ys = select(small, real(y) * up, real(y));
    final xs = select(small, real(x) * up, real(x));
    final gap = add(SubI64(ys.bits, xs.bits));
    // Beyond 64 exponent units the angle differs from an axis by less
    // than 2^-63, except that a small angle is the quotient itself.
    returnIf(
      either(not(y), add(SignedLessI64(gap, word(-64 << 52)))),
      () => real(
        either(
          sign,
          add(
            SelectI64(left, whole, add(SelectI64(y, (ys / xs).bits, word(0)))),
          ),
        ),
      ),
    );
    returnIf(
      either(not(x), add(SignedLessI64(word(64 << 52), gap))),
      () => real(either(sign, quarter)),
    );
    final mantissa = either(fraction(xs.bits), one);
    block.end = Jump(
      compute.edge([
        add(AddI64(mantissa, gap)),
        either(mantissa, both(v, word(0x8000000000000000))),
      ]),
    );
  }

  /// Turn the point (`x`, `y`) by the nearest listed direction, where x is
  /// one if absent. With [gap] between the encodings of y and |x|
  /// rounded to a power of two, y/|x| is within a factor of 3/2 of a
  /// nonzero finite tangent. The two products of the numerator are exact
  /// and so is their difference. Outside the listed range the quotient
  /// is below .094 and otherwise below 1/5.
  _Real _direction(ValueId sign, _Real y, ValueId? x, ValueId gap) {
    final units = add(
      ShiftRightI64(block.offset(gap, (4 << 52) + (1 << 51)), 52, signed: true),
    );
    final floor = add(SelectI64(negative(units), word(0), units));
    final index = add(SelectI64(earlier(floor, word(8)), floor, word(8)));
    var row = add(
      AddI64(
        add(DataAddress(_directions.symbol)),
        add(MulI64(index, word(64))),
      ),
    );
    if (x != null) {
      final left = add(ShiftRightI64(x, 63));
      row = add(AddI64(row, add(MulI64(left, word(32)))));
    }
    _Real read(int i) => real(add(LoadF64(row, 8 * i)));
    final c = read(0), s = read(1), high = read(2), low = read(3);
    _Real along(_Real t) => x == null ? t : t * real(x);
    final p = along(c), q = s * y;
    final inverse = literal(1.0) / (p - q);
    final n = (c * y).plusProduct(s, x == null ? literal(1.0) : real(x));
    final z = n * inverse;
    // n - z*(p-q). The larger product cancels first.
    final error = n.minusProduct(z, p).plusProduct(z, q) * inverse;
    final square = z * z;
    final tail = square.balanced(_atanCoefficients);
    final angle = high + (z + (low + error).plusProduct(z * square, tail));
    return real(either(both(sign, word(0x8000000000000000)), angle.bits));
  }
}
