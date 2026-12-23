part of 'math.dart';

/// Three numbers for each multiple of pi/32 below pi. The first two are its
/// sine and its cosine times a factor near one, with which their quotient is
/// the tangent to 64 bits. The third is the first negated.
const _turns = <double>[
  0.0, 1.0, 0.0, //
  0.09801714032969921, 0.9951847266736042, -0.09801714032969921, //
  0.19509032201652612, 0.9807852804052306, -0.19509032201652612, //
  0.29028467725452456, 0.9569403357324139, -0.29028467725452456, //
  0.382683432365154, 0.9238795325114418, -0.382683432365154, //
  0.4713967368263241, 0.8819212643489658, -0.4713967368263241, //
  0.5555702330209229, 0.8314696123045218, -0.5555702330209229, //
  0.6343932841651791, 0.7730104533646057, -0.6343932841651791, //
  0.7071067811865476, 0.7071067811865476, -0.7071067811865476, //
  0.7730104533646057, 0.6343932841651791, -0.7730104533646057, //
  0.8314696123045218, 0.5555702330209229, -0.8314696123045218, //
  0.8819212643489658, 0.4713967368263241, -0.8819212643489658, //
  0.9238795325114418, 0.382683432365154, -0.9238795325114418, //
  0.9569403357324139, 0.29028467725452456, -0.9569403357324139, //
  0.9807852804052306, 0.19509032201652612, -0.9807852804052306, //
  0.9951847266736042, 0.09801714032969921, -0.9951847266736042, //
  1.0, 0.0, -1.0, //
  0.9951847266736042, -0.09801714032969921, -0.9951847266736042, //
  0.9807852804052306, -0.19509032201652612, -0.9807852804052306, //
  0.9569403357324139, -0.29028467725452456, -0.9569403357324139, //
  0.9238795325114418, -0.382683432365154, -0.9238795325114418, //
  0.8819212643489658, -0.4713967368263241, -0.8819212643489658, //
  0.8314696123045218, -0.5555702330209229, -0.8314696123045218, //
  0.7730104533646057, -0.6343932841651791, -0.7730104533646057, //
  0.7071067811865476, -0.7071067811865476, -0.7071067811865476, //
  0.6343932841651791, -0.7730104533646057, -0.6343932841651791, //
  0.5555702330209229, -0.8314696123045218, -0.5555702330209229, //
  0.4713967368263241, -0.8819212643489658, -0.4713967368263241, //
  0.382683432365154, -0.9238795325114418, -0.382683432365154, //
  0.29028467725452456, -0.9569403357324139, -0.29028467725452456, //
  0.19509032201652612, -0.9807852804052306, -0.19509032201652612, //
  0.09801714032969921, -0.9951847266736042, -0.09801714032969921, //
];

/// The tangent of [radians].
double tan(num radians) {
  final x = radians.toDouble(), exponent = _exponentOf(x);
  // Below 2^-27 it is x.
  if (exponent < 996) return x;
  var turns = 0, angle = x, tail = -0.0;
  // From 4096 on a count of steps has more than 16 bits.
  if (exponent >= 1035) {
    final int quarters;
    (quarters, angle, tail) = _wideAngle(x, exponent);
    turns = quarters << 4;
  }
  // As in [_circular], for steps that are 16 times as short.
  const bias = 6755399441055744.0;
  final rounded = productSum(bias, angle, 10.18591635788130);
  final steps = rounded - bias;
  final part = productSum(angle, steps, -1.5707963267923333 / 16);
  final (r, rest) = _leadingSum(part, steps * (-2.5633441515839558e-12 / 16));
  final l = productSum(rest, steps, -1.0562999066987428e-23 / 16) + tail;
  return _tangentAfter(turns + doubleBits(rounded), r, l);
}

/// The tangent of [r] + [l] after [turns] of pi/32.
///
/// It is y/z for y = s+c*t, z = c-s*t, the tangent t of r + l and the row
/// (s, c, -s) of the turns. What the roundings of t, y, z and the quotient
/// leave out is added to that.
double _tangentAfter(int turns, double r, double l) {
  // (tan(r)/r-1)/r^2, interpolated at the roots of T4 for r up to pi/64.
  final square = r * r;
  final a = productSum(0.333333333333331, 0.13333333336440162, square);
  final b = productSum(0.0539681895168264, 0.021912263436739136, square);
  final others = productSum(a, b, square * square);
  final (t, tLow) = _leadingSum(r, productSum(l, r * square, others));
  final row = 3 * (turns & 31);
  final s = entryOf(_turns, row), c = entryOf(_turns, row + 1);
  final minus = entryOf(_turns, row + 2);
  // Both products are zero or at most as large as what they change, so the
  // differences of the sums are exact.
  final y = productSum(s, c, t), z = productSum(c, minus, t);
  final yLow = productSum(productError(c, t, y - s), c, tLow);
  final zLow = productSum(productError(minus, t, z - c), minus, tLow);
  final inverse = 1 / z, tangent = y * inverse;
  final over = productSum(productError(tangent, z, y), tangent, zLow);
  return productSum(tangent, yLow - over, inverse);
}
