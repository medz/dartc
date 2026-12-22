part of 'math.dart';

/// 2^(j/32), each after the relative error of its rounding.
const _powersOfTwo = <double>[
  0.0, 1.0, //
  4.9997448722726326e-17, 1.0218971486541166, //
  8.189317638195514e-17, 1.0442737824274138, //
  -7.402825309426177e-17, 1.0671404006768237, //
  -2.7939114859515733e-17, 1.0905077326652577, //
  9.341710609905044e-17, 1.1143867425958924, //
  7.826573258636075e-17, 1.1387886347566916, //
  3.2904726646008416e-17, 1.1637248587775775, //
  3.3484623336251524e-17, 1.189207115002721, //
  -6.346552106729484e-17, 1.215247359980469, //
  3.7508542013031266e-17, 1.241857812073484, //
  2.1023049675215714e-18, 1.2690509571917332, //
  1.9572585293112036e-17, 1.2968395546510096, //
  -2.1571477251208756e-17, 1.3252366431597413, //
  5.68648095791174e-17, 1.3542555469368927, //
  -4.8923067513522756e-17, 1.383909881963832, //
  -6.835808657661923e-17, 1.4142135623730951, //
  -2.092304381843353e-17, 1.4451808069770467, //
  -2.3591094770850053e-17, 1.4768261459394993, //
  -6.735219232374683e-17, 1.5091644275934228, //
  5.1548301170786783e-17, 1.5422108254079407, //
  -6.432131775424189e-18, 1.5759808451078865, //
  1.5341410053603723e-17, 1.6104903319492543, //
  -6.152602891550265e-17, 1.645755478153965, //
  4.875160526227061e-17, 1.681792830507429, //
  -1.0772487078934056e-17, 1.718619298122478, //
  1.685487290628973e-17, 1.7562521603732995, //
  1.01562190116415e-17, 1.7947090750031072, //
  1.790126907604513e-17, 1.8340080864093424, //
  -3.266924100901318e-17, 1.8741676341103, //
  -5.5450656186394274e-17, 1.9152065613971474, //
  4.578491527706009e-17, 1.9571441241754002, //
];

/// For each of 32 intervals between 0.6796875 and 1.359375 a centre c, a
/// factor k of at most seven bits near 1/c, c*k-1 and -log(k) in two terms.
/// The interval around one has c = k = 1. The high term has no bit below
/// 2^-41, so adding the high part of a multiple of ln(2) is exact.
const _logRows = <double>[
  0.6875,
  1.453125,
  -0.0009765625,
  -0.37371640979108633,
  -2.4977460858617273e-12,
  0.703125,
  1.421875,
  -0.000244140625,
  -0.3519764231532463,
  -3.931897398968193e-12,
  0.71875,
  1.390625,
  -0.00048828125,
  -0.3297532863653032,
  -7.164770900287833e-12,
  0.734375,
  1.359375,
  -0.001708984375,
  -0.30702503529028036,
  -4.631505071912565e-12,
  0.75,
  1.328125,
  -0.00390625,
  -0.28376817312528146,
  -5.363134038400932e-12,
  0.765625,
  1.3125,
  0.0048828125,
  -0.271933715477644,
  -5.997758629252121e-12,
  0.78125,
  1.28125,
  0.0009765625,
  -0.24783616390413954,
  -4.4171755371315547e-13,
  0.796875,
  1.25,
  -0.00390625,
  -0.22314355131311459,
  -1.0951704113708883e-12,
  0.8125,
  1.234375,
  0.0029296875,
  -0.21056476910598576,
  -1.3638769807710745e-12,
  0.828125,
  1.203125,
  -0.003662109375,
  -0.18492233849246986,
  -1.5421305604413734e-12,
  0.84375,
  1.1875,
  0.001953125,
  -0.17185025692378986,
  -2.869365384689896e-12,
  0.859375,
  1.15625,
  -0.00634765625,
  -0.1451820098409371,
  -3.560798793723432e-12,
  0.875,
  1.140625,
  -0.001953125,
  -0.13157635778770782,
  -1.011452054010013e-12,
  0.890625,
  1.125,
  0.001953125,
  -0.11778303565552051,
  -8.629474042969438e-13,
  0.90625,
  1.109375,
  0.00537109375,
  -0.10379679368088546,
  -7.581073923016376e-13,
  0.921875,
  1.078125,
  -0.006103515625,
  -0.07522342123593262,
  -1.6549063876898699e-12,
  0.9375,
  1.0625,
  -0.00390625,
  -0.06062462181580486,
  -6.299848199383311e-13,
  0.953125,
  1.046875,
  -0.002197265625,
  -0.045809536030901654,
  -3.925490088917062e-13,
  0.96875,
  1.03125,
  -0.0009765625,
  -0.03077165866670839,
  -4.529814257790929e-14,
  0.984375,
  1.015625,
  -0.000244140625,
  -0.015504186535963527,
  -1.7274567499706107e-15,
  1.0,
  1.0,
  0.0,
  0.0,
  0.0,
  1.03125,
  0.96875,
  -0.0009765625,
  0.03174869831400429,
  5.760144989774553e-13,
  1.0625,
  0.9375,
  -0.00390625,
  0.06453852113736502,
  2.0614806739842207e-13,
  1.09375,
  0.9140625,
  -0.000244140625,
  0.0898563291211758,
  6.85242901210438e-13,
  1.125,
  0.890625,
  0.001953125,
  0.11583181552487076,
  2.509424976252708e-13,
  1.15625,
  0.859375,
  -0.00634765625,
  0.15154989812435815,
  2.842786732663313e-12,
  1.1875,
  0.84375,
  0.001953125,
  0.1698990367949591,
  4.383710744723666e-13,
  1.21875,
  0.8203125,
  -0.000244140625,
  0.19806991376026417,
  1.8296235318501246e-12,
  1.25,
  0.796875,
  -0.00390625,
  0.22705745063285576,
  2.4903230623768357e-12,
  1.28125,
  0.78125,
  0.0009765625,
  0.24686007792843156,
  3.0942329426396442e-12,
  1.3125,
  0.765625,
  0.0048828125,
  0.2670627852421603,
  6.884929735995119e-12,
  1.34375,
  0.7421875,
  -0.002685546875,
  0.2981533723141183,
  4.95801677641235e-12,
];

/// The encoding where the first interval begins.
const _logStart = 0x3fe5c00000000000;

/// ln(2) in two terms. The first has 32 bits, so its product with an exponent
/// is exact.
const _ln2High = 0.6931471803691238;
const _ln2Low = 1.9082149292705877e-10;

/// The encoding of [x] without its sign and digits.
int _exponentOf(double x) => (doubleBits(x) << 1) >>> 53;

/// Whether [bits] encode a number that is positive, finite and not subnormal.
bool _isPlain(int bits) => bits >>> 52 >= 1 && bits >>> 52 < 2047;

/// The encoding of a positive subnormal number, with an exponent below zero as
/// if there were one.
int _subnormalBits(double x) =>
    doubleBits(x * 18014398509481984.0) - (54 << 52);

/// The number e to the power of [x].
double exp(num x) => _exponential(x.toDouble(), 0, 0);

/// The natural logarithm of [x].
double log(num x) {
  final value = x.toDouble();
  var bits = doubleBits(value);
  if (!_isPlain(bits)) {
    if (value == 0) return double.negativeInfinity;
    if (value < 0) return double.nan;
    if (value.isNaN || value == double.infinity) return value;
    bits = _subnormalBits(value);
  }
  final (base, low, z) = _logTerms(bits);
  // Next to one the base is zero and the first sum is exact. Elsewhere the
  // logarithm is above 1/70 and s below 2^-10.
  final (high, rest) = _leadingSum(base, z);
  final s = z * z;
  // (log(1+z)-z+s/2)/(z*s), interpolated at the roots of T7 on the largest z.
  final a = productSum(0.3333333333333333, -0.25000000000065453, z);
  final b = productSum(0.200000000000595, -0.16666665327796829, z);
  final c = productSum(0.14285713068549968, -0.12506846445165004, z);
  final d = productSum(c, 0.11117335191185838, s);
  final series = productSum(a, productSum(b, d, s), s);
  return high + productSum(rest + low, s, productSum(-0.5, z, series));
}

/// The logarithm of the number that [bits] encode as the sum of the first two
/// results and log(1+z) for the third.
///
/// With 2^e * m for the number and m in the interval of a row, z is m*k-1. m-c
/// has at most 46 bits and k seven, so the product is exact, and z is a
/// multiple of 2^-59 below 81/4096.
(double, double, double) _logTerms(int bits) {
  final above = bits - _logStart, row = 5 * (above >>> 47 & 31);
  final scale = (above >> 52).toDouble();
  final m = doubleFromBits(bits - (above & -1 << 52));
  return (
    productSum(entryOf(_logRows, row + 3), scale, _ln2High),
    productSum(entryOf(_logRows, row + 4), scale, _ln2Low),
    productSum(
      entryOf(_logRows, row + 2),
      m - entryOf(_logRows, row),
      entryOf(_logRows, row + 1),
    ),
  );
}

/// The logarithm in two terms.
(double, double) _logOf(int bits) {
  final (base, low, z) = _logTerms(bits);
  final s = z * z, slope = -0.5 * z, square = -0.5 * s;
  // The base is zero or larger than z, so subtracting it from the sum is
  // exact. The rest has the errors of both sums.
  final sum = base + (z + square), rest = z - (sum - base) + square;
  // As in [log] at the roots of T8, since the exponent makes errors larger.
  final a = productSum(0.3333333333333333, -0.24999999999999997, z);
  final b = productSum(0.20000000000136012, -0.16666666666791347, z);
  final c = productSum(0.14285712546807408, -0.12499998405989696, z);
  final d = productSum(0.1111822463978298, -0.10006520773156155, z);
  final series = productSum(a, productSum(b, productSum(c, d, s), s), s);
  final tail = productSum(productError(slope, z, square), z * s, series);
  return _leadingSum(sum, rest + low + tail);
}

/// e to the power of [x] + [tail] with the bit [sign].
///
/// With x = (32*n+j)*ln(2)/32 + r it is 2^n * 2^(j/32) * e^r.
double _exponential(double x, double tail, int sign) {
  // The sum has the count of steps in its last bits. It has at most 17 for an
  // x that matters.
  const bias = 6755399441055744.0;
  final rounded = productSum(bias, x, 32 * 1.4426950408889634);
  final steps = rounded - bias, count = doubleBits(rounded), j = count & 31;
  final power = entryOf(_powersOfTwo, 2 * j + 1);
  final bits = doubleBits(power) + (count - j << 47);
  final r =
      productSum(x, steps, -_ln2High / 32) +
      productSum(tail, steps, -_ln2Low / 32);
  // (e^r-1-r)/s, interpolated at the roots of T5 on [-.0109,.0109].
  final s = r * r;
  final a = productSum(0.5, 0.16666666666581323, r);
  final b = productSum(0.041666666666559986, 0.008333362430989848, r);
  final c = productSum(b, 0.0013888925260947679, s);
  final low = productSum(entryOf(_powersOfTwo, 2 * j) + r, s, a);
  final change = productSum(low, s * s, c);
  // Below 512 neither the result nor its power of two leaves the range.
  if (_exponentOf(x) >= 1023 + 9) return _farExponential(x, bits, change, sign);
  final result = doubleFromBits(bits | sign);
  return productSum(result, result, change);
}

/// The result p + p*[change] for a power of two p with the encoding [bits]
/// that can be out of range.
double _farExponential(double x, int bits, double change, int sign) {
  if (x.isNaN) return x;
  final double magnitude;
  if (x > 710) {
    magnitude = double.infinity;
  } else if (x < -746) {
    magnitude = 0;
  } else {
    // 2^1000 and its inverse bring p into the range and back.
    final power = doubleFromBits(bits + (x < 0 ? 1000 << 52 : -1000 << 52));
    final scale = x < 0 ? 9.332636185032189e-302 : 1.0715086071862673e301;
    magnitude = productSum(power, power, change) * scale;
  }
  return doubleFromBits(doubleBits(magnitude) | sign);
}

double _power(double x, double y) {
  var base = doubleBits(x), sign = 0;
  final exponent = _exponentOf(y);
  // An exponent from 2^-64 to 2^64 for a plain base needs no more care.
  if (!_isPlain(base) || exponent < 959 || exponent >= 1087) {
    if (y == 0 || x == 1) return 1;
    if (x.isNaN || y.isNaN) return double.nan;
    final a = x.abs(), b = y.abs(), isPositive = y > 0;
    final limit = a > 1 == isPositive ? double.infinity : 0.0;
    if (b == double.infinity) return a == 1 ? 1 : limit;
    // From 2^53 on all numbers are even.
    final whole = b < 9007199254740992 ? truncated(b) : 0;
    final isWhole = b >= 9007199254740992 || whole.toDouble() == b;
    if (whole.isOdd && isWhole) sign = base & 1 << 63;
    if (a == 0 || a == double.infinity) {
      return doubleFromBits(doubleBits(limit) | sign);
    }
    if (x < 0 && !isWhole) return double.nan;
    // The logarithm of another number than one is between 2^-54 and 745.
    if (a == 1 || exponent < 959) return doubleFromBits(doubleBits(1) | sign);
    if (exponent >= 1087) return limit;
    base = doubleBits(a);
    if (base >>> 52 == 0) base = _subnormalBits(a);
  }
  final (high, low) = _logOf(base);
  final product = high * y;
  final error = productSum(productError(high, y, product), low, y);
  return _exponential(product, error, sign);
}

/// [a] + [b] and the error of it, if [a] is zero or not less than [b].
(double, double) _leadingSum(double a, double b) {
  final sum = a + b;
  return (sum, b - (sum - a));
}

/// [a] + [b] and the error of it.
(double, double) _sum(double a, double b) {
  final sum = a + b, second = sum - a;
  return (sum, a - (sum - second) + (b - second));
}

/// [value] - [x] * [y] for a product that is close to it.
double _minusProduct(double value, double x, double y) {
  final product = x * y;
  return value - product - productError(x, y, product);
}
