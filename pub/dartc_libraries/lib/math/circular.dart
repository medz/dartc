part of 'math.dart';

/// The digits of 2/pi after the point to base 2^27, after two zeros.
const _reciprocalOfPi = <int>[
  0,
  0,
  0x517cc1b,
  0x3939105,
  0x253f84e,
  0x57d1f53,
  0x26ee06d,
  0x58a5664,
  0x7887208,
  0x1fe5163,
  0x55ef5de,
  0x1586dc9,
  0xdc7484,
  0x4dd2e00,
  0x3249775,
  0x274648,
  0x39fc3bd,
  0x31cb129,
  0x539f744,
  0x8d7d4b,
  0x5768909,
  0x699c702,
  0x35a2fbf,
  0x104e647,
  0x2c7306a,
  0x339f49c,
  0x422fc5d,
  0x77e4a0e,
  0x63ff12f,
  0x7fde059,
  0x407f797,
  0x4462d68,
  0x14da3ed,
  0x5367ecf,
  0x13e584d,
  0x5d3d18f,
  0x6cd3cbf,
  0x6a2d752,
  0x3dd63f5,
  0x797c5ec,
  0x7a0e73e,
  0x78a5292,
  0x7535fda,
  0x7ec47e3,
  0x2ba10ac,
  0x33046f,
  0x63db5d5,
  0x7c33ef0,
  0x4135e86,
];

/// The sine after each number of quarter turns as b + m*(first + s*(others)) +
/// (t0+t1*r)*l, with b = b0+b1*r and m = s*b. A row has b0, b1, t0, t1, the
/// first coefficient and the six others. b is r or 1 with a sign.
///
/// The others are (sin(r)/r-1+s/6)/s^2 and (cos(r)-1+s/2)/s^2, interpolated at
/// the roots of T6 for s up to .6174.
const _quadrants = <double>[
  ...[0, 1, 1, 0, -1 / 6],
  ..._sines,
  ...[1, 0, 0, -1, -1 / 2],
  ..._cosines,
  ...[0, -1, -1, 0, -1 / 6],
  ..._sines,
  ...[-1, 0, 0, 1, -1 / 2],
  ..._cosines,
];
const _sines = <double>[
  0.008333333333333333,
  -0.0001984126984126896,
  2.7557319222319707e-06,
  -2.505210723358984e-08,
  1.6058683819279562e-10,
  -7.595269958341658e-13,
];
const _cosines = <double>[
  0.041666666666666664,
  -0.001388888888888739,
  2.480158729875654e-05,
  -2.7557317266987467e-07,
  2.087614528041994e-09,
  -1.1382561273542965e-11,
];

/// tan(r + k*pi/4) = (a+b*t)/(c+d*t) for t = tan(r), in rows of k.
const _octants = <double>[
  ...[0, 1, 1, 0],
  ...[1, 1, 1, -1],
  ...[-1, 0, 0, 1],
  ...[-1, 1, 1, 1],
];

/// The sine of [radians].
double sin(num radians) => _circular(radians.toDouble(), 0);

/// The cosine of [radians].
double cos(num radians) => _circular(radians.toDouble(), 1);

/// The sine [turns] quarter turns after [x].
double _circular(double x, int turns) {
  final exponent = _exponentOf(x);
  // Below 2^-27 the cosine is one and the sine x.
  if (exponent < 996) return turns == 0 ? x : 1;
  final (count, r, l) = _angle(x, exponent, 0);
  final row = 11 * (count + turns & 3), s = r * r;
  double at(int index) => entryOf(_quadrants, row + index);
  final b = productSum(at(0), at(1), r), m = s * b;
  final (sum, error) = _leadingSum(b, m * at(4));
  final s2 = s * s;
  final first = productSum(at(5), at(6), s);
  final second = productSum(at(7), at(8), s);
  final third = productSum(at(9), at(10), s);
  final others = productSum(first, productSum(second, third, s2), s2);
  final low = error + l * productSum(at(2), at(3), r);
  return sum + productSum(low, m * s, others);
}

/// The tangent of [radians].
double tan(num radians) {
  final x = radians.toDouble(), exponent = _exponentOf(x);
  if (exponent < 996) return x;
  final (count, r, l) = _angle(x, exponent, 1);
  final s = r * r, low = productSum(l, r * s, _tangentTail(s));
  final row = 4 * (count & 3);
  // A slope is a unit or zero, so its products are exact.
  (double, double) side(int at) {
    final base = entryOf(_octants, at), slope = entryOf(_octants, at + 1);
    final sum = productSum(base, slope, r);
    return (sum, productSum(productSum(base - sum, slope, r), slope, low));
  }

  // The error of the quotient corrects the roundings before it.
  final (n, nl) = side(row);
  final (d, dl) = side(row + 2);
  final inverse = 1 / (d + dl), quotient = (n + nl) * inverse;
  final error = _minusProduct(n, quotient, d) + (nl - quotient * dl);
  return productSum(quotient, error, inverse);
}

/// (tan(r)/r-1)/s for s = r^2, interpolated at the roots of T9 for s up to
/// .1545.
double _tangentTail(double s) {
  final s2 = s * s;
  final a = productSum(0.33333333333333337, 0.1333333333332817, s);
  final b = productSum(0.05396825397715423, 0.02186948794660502, s);
  final c = productSum(0.008863255046634133, 0.003591766339649573, s);
  final last = productSum(0.0005655977079464116, 0.00031908800795915805, s);
  final d = productSum(0.0014597497165776316, last, s);
  return productSum(productSum(a, b, s2), productSum(c, d, s2), s2 * s2);
}

/// The number of steps in [x] modulo 4 and the rest in two terms. A step is
/// pi/2, or half of it if [halves] is 1.
(int, double, double) _angle(double x, int exponent, int halves) {
  if (exponent >= 1038) return _wideAngle(x, exponent, halves);
  // The first two terms of a step have 37 bits. A count has 16 here, so their
  // products are exact.
  const bias = 6755399441055744.0;
  final isHalf = halves != 0;
  final frequency = isHalf ? 1.2732395447351628 : 0.6366197723675814;
  final high = isHalf ? -0.7853981633961666 : -1.5707963267923333;
  final middle = isHalf ? -1.2816720757919779e-12 : -2.5633441515839558e-12;
  final low = isHalf ? -5.281499533493714e-24 : -1.0562999066987428e-23;
  final rounded = productSum(bias, x, frequency), steps = rounded - bias;
  // Where there are steps, x and their product are multiples of 2^-53 with a
  // difference below one, so it is exact and a multiple of the last bit of
  // the next product.
  final part = productSum(x, steps, high);
  final (r, rest) = _leadingSum(part, steps * middle);
  return (doubleBits(rounded), r, productSum(rest, steps, low));
}

/// Multiplies the digits of [x] by those of 2/pi that matter.
///
/// x is m * 2^(e-52). The digits before e~/27 - 2 only add multiples of four.
/// Eleven leave at least 215 bits after the point.
(int, double, double) _wideAngle(double x, int exponent, int halves) {
  if (exponent == 2047) return (0, double.nan, 0);
  const mask = (1 << 27) - 1, unit = 1.0 / (1 << 27);
  final e = exponent - 1023, index = e ~/ 27;
  final m = doubleBits(x) & (1 << 52) - 1 | 1 << 52;
  final a = m & mask, b = m >>> 27;
  var next = entryOf(_reciprocalOfPi, index + 11), carry = 0;
  var high = 0.0, low = 0.0;
  for (var i = 9; i > 0; i--) {
    final digit = entryOf(_reciprocalOfPi, index + 1 + i);
    final product = a * digit + b * next + carry;
    final (sum, error) = _sum((product & mask).toDouble(), high);
    high = sum * unit;
    low = (error + low) * unit;
    carry = product >>> 27;
    next = digit;
  }
  final digit = entryOf(_reciprocalOfPi, index + 1);
  final top = entryOf(_reciprocalOfPi, index);
  final second = a * digit + b * next + carry;
  final first = a * top + b * digit + (second >>> 27);
  final whole = (first & mask) << 27 | second & mask;

  // The last bits of the whole are after the point. The mask changes nothing
  // but tells that a shift by them is allowed.
  final bits = 54 - (e + 2 - 27 * index) - halves & 63;
  final count = whole + (1 << bits >>> 1) >>> bits;
  final (sum, error) = _sum((whole - (count << bits)).toDouble(), high);
  final scale = doubleFromBits(1023 - bits << 52);
  final (h, l) = _sum(sum * scale, (error + low) * scale);
  final step = halves != 0 ? pi / 4 : pi / 2;
  final stepLow = halves != 0 ? _piLow / 4 : _piLow / 2;
  final product = h * step;
  final rest = productError(h, step, product) + l * step + h * stepLow;
  final (r, tail) = _sum(product, rest);
  return x < 0 ? (-count, -r, -tail) : (count, r, tail);
}
