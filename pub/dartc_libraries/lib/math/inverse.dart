part of 'math.dart';

/// What [pi] leaves out.
const _piLow = 1.2246467991473532e-16;

/// The sum of an angle and a number, with the rounding of both.
double _angleSum(double angle, double low, double part, double rest) {
  final (sum, error) = _leadingSum(angle, part);
  return sum + (error + (low + rest));
}

/// [value], which is not negative, with the sign of [sign].
double _signed(double value, double sign) =>
    doubleFromBits(doubleBits(value) | doubleBits(sign) & 1 << 63);

/// The angle from -pi/2 to pi/2 with the sine [x].
double asin(num x) {
  final sine = x.toDouble(), t = sine.abs();
  if (t <= 0.5) return productSum(sine, sine, _arcTail(sine * sine));
  if (!(t < 1)) return t == 1 ? _signed(pi / 2, sine) : double.nan;
  final (root, rest) = _chord(t);
  return _signed(_angleSum(pi / 2, _piLow / 2, -root, -rest), sine);
}

/// The angle from zero to pi with the cosine [x].
double acos(num x) {
  final cosine = x.toDouble(), t = cosine.abs();
  if (t <= 0.5) {
    final rest = cosine * _arcTail(cosine * cosine);
    return _angleSum(pi / 2, _piLow / 2, -cosine, -rest);
  }
  if (!(t < 1)) return t == 1 ? (cosine < 0 ? pi : 0) : double.nan;
  final (root, rest) = _chord(t);
  return cosine < 0 ? _angleSum(pi, _piLow, -root, -rest) : root + rest;
}

/// The angle with the cosine [t] between 1/2 and one, in two terms.
///
/// It is 2*asin(sqrt(s)) for s = (1-t)/2, where the difference is exact.
(double, double) _chord(double t) {
  final s = 0.5 * (1 - t), a = squareRoot(s), root = a + a;
  // The first correction is for the rounding of the root.
  final rest = _minusProduct(s, a, a) / a;
  return (root, productSum(rest, root, _arcTail(s)));
}

/// asin(sqrt(s))/sqrt(s)-1, interpolated at the roots of T13 for s up to 1/4.
double _arcTail(double s) {
  final s2 = s * s, s4 = s2 * s2;
  final a = productSum(0.16666666666666669, 0.07499999999998433, s);
  final b = productSum(0.04464285714635543, 0.030381944138531247, s);
  final c = productSum(0.02237217294214989, 0.017352392720869973, s);
  final d = productSum(0.013971212973552933, 0.011479177415184906, s);
  final e = productSum(0.01032281435018578, 0.005457506718640358, s);
  final last = productSum(-0.014851887071247204, 0.028757851367421566, s);
  final f = productSum(0.01740087944269402, last, s);
  final middle = productSum(productSum(c, d, s2), productSum(e, f, s2), s4);
  return s * productSum(productSum(a, b, s2), middle, s4);
}

/// Directions (c, s) with the tangent 0, 1/8, 1/4, 1/2, 1, 2, 4, 8 and
/// infinity, each before its reflection to a negative c. A row has c, -s and
/// the angle in two terms. c and s are powers of two, one or zero.
const _directions = <double>[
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
];

/// The angle from -pi/2 to pi/2 with the tangent [x].
double atan(num x) {
  final tangent = x.toDouble(), y = tangent.abs();
  if (y < double.infinity) {
    return _direction(tangent, y, 1, doubleBits(y) - doubleBits(1));
  }
  return tangent.isNaN ? tangent : _signed(pi / 2, tangent);
}

/// The angle of the vector ([b], [a]), with the sign of [a].
double atan2(num a, num b) {
  final u = a.toDouble(), v = b.toDouble();
  final y = u.abs(), x = v.abs();
  // Then no product or quotient below leaves the range.
  bool isMiddle(double value) => (_exponentOf(value) - 768) >>> 9 == 0;
  if (isMiddle(x) && isMiddle(y)) {
    return _direction(u, y, v, doubleBits(y) - doubleBits(x));
  }
  return _farDirection(u, v, y, x);
}

/// Answers for the axes and for angles that are the quotient itself, and
/// moves the others into the middle of the range.
double _farDirection(double u, double v, double y, double x) {
  if (u.isNaN || v.isNaN) return double.nan;
  if (x == double.infinity || y == double.infinity) {
    // Beside it a finite number is like zero.
    final isDiagonal = x == y;
    return _farDirection(
      _signed(isDiagonal || y > x ? 1 : 0, u),
      _signed(isDiagonal || x > y ? 1 : 0, v),
      isDiagonal || y > x ? 1 : 0,
      isDiagonal || x > y ? 1 : 0,
    );
  }
  final isLeft = v.isNegative;
  if (y == 0) return _signed(isLeft ? pi : 0, u);
  if (x == 0) return _signed(pi / 2, u);
  // Subnormal numbers get an ordinary exponent.
  final isSmall = _exponentOf(y) < 64 && _exponentOf(x) < 64;
  final scale = isSmall ? 18014398509481984.0 : 1.0;
  final up = y * scale, right = x * scale;
  final gap = doubleBits(up) - doubleBits(right);
  // By this distance the angle is less than 2^-63 from an axis.
  if (gap < -64 << 52) return _signed(isLeft ? pi : up / right, u);
  if (gap > 64 << 52) return _signed(pi / 2, u);
  final bits = doubleBits(right) & (1 << 52) - 1 | doubleBits(1);
  return _direction(
    u,
    doubleFromBits(bits + gap),
    _signed(doubleFromBits(bits), v),
    gap,
  );
}

/// The angle of ([x], [y]) with the sign of [sign], where [gap] is between the
/// encodings of [y] and of the magnitude of [x].
///
/// It turns the vector by the nearest of [_directions]. The quotient is within
/// a factor of 3/2 of its tangent, so the products of the numerator are exact
/// and so is their difference. The rest has a tangent below 1/5.
double _direction(double sign, double y, double x, int gap) {
  final steps = gap + (4 << 52) + (1 << 51) >> 52;
  final row =
      8 *
          (steps < 0
              ? 0
              : steps > 8
              ? 8
              : steps) +
      (x < 0 ? 4 : 0);
  final c = entryOf(_directions, row), s = entryOf(_directions, row + 1);
  final p = c * x, q = s * y, inverse = 1 / (p - q);
  final n = productSum(c * y, s, x), z = n * inverse;
  final error = productSum(_minusProduct(n, z, p), z, q) * inverse;
  final square = z * z;
  final low = productSum(
    entryOf(_directions, row + 3) + error,
    z * square,
    _tangentArcTail(square),
  );
  return _signed(entryOf(_directions, row + 2) + (z + low), sign);
}

/// (atan(z)-z)/z^3 for s = z^2, interpolated at the roots of T8 for s up to
/// .041.
double _tangentArcTail(double s) {
  final s2 = s * s;
  final a = productSum(-0.3333333333333333, 0.1999999999999654, s);
  final b = productSum(-0.14285714283939355, 0.11111110763789352, s);
  final c = productSum(-0.09090875650784024, 0.07690553830494057, s);
  final d = productSum(-0.06615397944943685, 0.05090292930199413, s);
  return productSum(productSum(a, b, s2), productSum(c, d, s2), s2 * s2);
}
