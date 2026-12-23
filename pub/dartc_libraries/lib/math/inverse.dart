part of 'math.dart';

/// What [pi] leaves out.
const _piLow = 1.2246467991473532e-16;

/// [value], which is not negative, with the sign of [sign].
double _signed(double value, double sign) =>
    doubleBits(sign) < 0 ? -value : value;

/// The angle from -pi/2 to pi/2 with the sine [x].
///
/// Beyond 1/2 it is pi/2-2*asin(sqrt(s)) for s = (1-x)/2, and else asin(x) for
/// s = x^2. Which of them is no branch, since programs mix both.
double asin(num x) {
  final sine = x.toDouble(), t = sine.abs();
  if (!(t < 1)) return t <= 1 ? _signed(pi / 2, sine) : double.nan;
  final isLarge = t > 0.5, half = productSum(0.5, -0.5, t), square = t * t;
  final s = isLarge ? half : square, root = squareRoot(s);
  final twice = -2 * root, missing = _rootRest(root, s) + _piLow / 2;
  final angle = _angleSum(
    isLarge ? pi / 2 : 0,
    isLarge ? twice : t,
    isLarge ? missing : 0,
    s,
  );
  return _signed(angle, sine);
}

/// The angle from zero to pi with the cosine [x], in the steps of [asin].
double acos(num x) {
  final cosine = x.toDouble(), t = cosine.abs();
  if (!(t < 1)) return t <= 1 ? (cosine < 0 ? pi : 0) : double.nan;
  final isLarge = t > 0.5, half = productSum(0.5, -0.5, t), square = t * t;
  final s = isLarge ? half : square, root = squareRoot(s);
  final twice = root + root, missing = _rootRest(root, s);
  final right = -missing, left = missing + _piLow, isLeft = cosine < 0;
  final base = isLeft ? pi : 0.0, part = isLeft ? -twice : twice;
  final rest = isLeft ? left : right;
  return _angleSum(
    isLarge ? base : pi / 2,
    isLarge ? part : -cosine,
    isLarge ? rest : _piLow / 2,
    s,
  );
}

/// What twice [root] has more than twice the root of [s].
double _rootRest(double root, double s) => productError(root, root, s) / root;

/// The sum of an angle, [part]*asin(sqrt(s))/sqrt(s) and [rest]. The angle is
/// zero or not less than [part].
double _angleSum(double angle, double part, double rest, double s) {
  // (asin(sqrt(s))/sqrt(s)-1)/s, interpolated at the roots of T13 for s up to
  // 1/4.
  final s2 = s * s, s4 = s2 * s2;
  final a = productSum(0.16666666666666669, 0.07499999999998433, s);
  final b = productSum(0.04464285714635543, 0.030381944138531247, s);
  final c = productSum(0.02237217294214989, 0.017352392720869973, s);
  final d = productSum(0.013971212973552933, 0.011479177415184906, s);
  final e = productSum(0.01032281435018578, 0.005457506718640358, s);
  final f = productSum(0.01740087944269402, -0.014851887071247204, s);
  final last = productSum(f, 0.028757851367421566, s2);
  final middle = productSum(productSum(c, d, s2), productSum(e, last, s2), s4);
  final series = productSum(productSum(a, b, s2), middle, s4);
  final (sum, error) = _leadingSum(angle, part);
  return sum + (error + productSum(rest, part * s, series));
}

/// Directions (c, t) with the tangent t/c, each with its angle and what that
/// has more than the exact one. From 1/8 to 8 there are two for each power of
/// two. The products of c and t with a number have at most one more bit.
const _directions = <double>[
  ...[1, 0, 0, 0],
  ...[1, 0.125, 0.12435499454676144, 3.1253241424539383e-18],
  ...[1, 0.1875, 0.18534794999569476, -4.180692268843079e-18],
  ...[1, 0.25, 0.24497866312686414, -1.0698755618734451e-17],
  ...[1, 0.375, 0.35877067027057225, 2.4623815582638635e-17],
  ...[1, 0.5, 0.4636476090008061, -2.2698777452961687e-17],
  ...[1, 0.75, 0.6435011087932844, -1.5834785051444286e-17],
  ...[1, 1, 0.7853981633974483, -3.061616997868383e-17],
  ...[1, 1.5, 0.982793723247329, -1.3903311031230998e-17],
  ...[1, 2, 1.1071487177940904, -9.40447137356638e-17],
  ...[1, 3, 1.2490457723982544, 2.196203799612311e-18],
  ...[1, 4, 1.3258176636680326, 8.824429373951136e-17],
  ...[1, 6, 1.4056476493802699, 8.922630138234492e-17],
  ...[1, 8, 1.446441332248135, -9.211323971545052e-17],
  ...[0, 1, 1.5707963267948966, -6.123233995736766e-17],
];

/// The angle from -pi/2 to pi/2 with the tangent [x].
double atan(num x) {
  final tangent = x.toDouble(), y = tangent.abs();
  if (!(y < double.infinity)) {
    return tangent.isNaN ? tangent : _signed(pi / 2, tangent);
  }
  final (angle, more) = _direction(y, 1, doubleBits(y) - doubleBits(1));
  return _signed(angle - more, tangent);
}

/// The angle of the vector ([b], [a]), with the sign of [a].
double atan2(num a, num b) {
  final u = a.toDouble(), v = b.toDouble();
  final y = u.abs(), x = v.abs();
  // Then no product or quotient below leaves the range.
  bool isMiddle(double value) => (_exponentOf(value) - 768) >>> 9 == 0;
  if (isMiddle(x) && isMiddle(y)) {
    return _turned(u, v, y, x, doubleBits(y) - doubleBits(x));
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
  return _turned(u, v, doubleFromBits(bits + gap), doubleFromBits(bits), gap);
}

/// The angle of ([x], [y]) in the quadrant of the signs of [v] and [u].
double _turned(double u, double v, double y, double x, int gap) {
  final (angle, more) = _direction(y, x, gap);
  final right = angle - more;
  final (sum, error) = _leadingSum(pi, -angle);
  final left = sum + (error + (_piLow + more));
  return _signed(v < 0 ? left : right, u);
}

/// The angle of ([x], [y]) as the first result without the second, where [gap]
/// is between the encodings of [y] and of [x].
///
/// It turns the vector to the nearest of [_directions]. The difference in the
/// numerator is exact, and the quotient z is below .132, so its rounding is a
/// small part of the angle's last bit.
(double, double) _direction(double y, double x, int gap) {
  final steps = gap + (4 << 52) - (1 << 50) >> 51;
  final least = steps < 0 ? 0 : steps, row = 4 * (least > 14 ? 14 : least);
  final c = entryOf(_directions, row), t = entryOf(_directions, row + 1);
  final across = productError(t, x, c * y), along = productSum(c * x, t, y);
  final z = across / along;
  // For a tangent itself the quotient near zero is exact, and elsewhere what
  // it leaves out is a small part of the angle.
  final rest = x == 1 ? 0.0 : productError(z, along, across) / along;
  // (atan(z)-z)/z^3 for s = z^2, interpolated at the roots of T7 for s up to
  // .0172.
  final s = z * z, s2 = s * s;
  final a = productSum(-0.3333333333333333, 0.19999999999998247, s);
  final b = productSum(-0.14285714284085999, 0.1111111054362295, s);
  final third = productSum(-0.0909081479480384, 0.07684246013288984, s);
  final last = productSum(third, -0.06322997096943042, s2);
  final series = productSum(a, productSum(b, last, s2), s2);
  final low = entryOf(_directions, row + 3) - rest;
  final more = productSum(low, z * s, series);
  return (entryOf(_directions, row + 2), z + more);
}
