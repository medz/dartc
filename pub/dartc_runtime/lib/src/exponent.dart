part of '../dartc_runtime.dart';

/// Nonnegative integer exponents stay in the integer domain. At each
/// iteration, result * base^remaining is unchanged modulo 2^64.
LirFunction _integerPower() {
  final f = WordBuilder(NumericFunction.integerPower.declaration);
  final b = f.block(2), loop = f.block(3), square = f.block(), done = f.block();
  b.end = Jump(loop.edge([...b.parameters, b.number(1)]));
  final [base, n, result] = loop.parameters;
  loop.end = Branch(n, square.edge(), done.edge());
  final odd = square.add(AndI64(n, square.number(1)));
  final product = square.add(MulI64(result, base));
  square.end = Jump(
    loop.edge([
      square.add(MulI64(base, base)),
      square.add(ShiftRightI64(n, 1)),
      square.add(SelectI64(odd, product, result)),
    ]),
  );
  done.end = Return(result);
  return f.finish();
}

// For t = 2^(j/32) nearest h, the relative residual (t-h)/t and the
// encoding of h less j units of 2^47. Adding the whole count of steps in
// these units then gives the encoding of h times a power of two. Use 80
// decimal places for the powers and logarithms before splitting.
const _expGrid = 'dartc:math.expGrid';
const _powers = [
  (0.0, 1.0),
  (4.9997448722726326e-17, 1.0218971486541166),
  (8.189317638195514e-17, 1.0442737824274138),
  (-7.402825309426177e-17, 1.0671404006768237),
  (-2.7939114859515733e-17, 1.0905077326652577),
  (9.341710609905044e-17, 1.1143867425958924),
  (7.826573258636075e-17, 1.1387886347566916),
  (3.2904726646008416e-17, 1.1637248587775775),
  (3.3484623336251524e-17, 1.189207115002721),
  (-6.346552106729484e-17, 1.215247359980469),
  (3.7508542013031266e-17, 1.241857812073484),
  (2.1023049675215714e-18, 1.2690509571917332),
  (1.9572585293112036e-17, 1.2968395546510096),
  (-2.1571477251208756e-17, 1.3252366431597413),
  (5.68648095791174e-17, 1.3542555469368927),
  (-4.8923067513522756e-17, 1.383909881963832),
  (-6.835808657661923e-17, 1.4142135623730951),
  (-2.092304381843353e-17, 1.4451808069770467),
  (-2.3591094770850053e-17, 1.4768261459394993),
  (-6.735219232374683e-17, 1.5091644275934228),
  (5.1548301170786783e-17, 1.5422108254079407),
  (-6.432131775424189e-18, 1.5759808451078865),
  (1.5341410053603723e-17, 1.6104903319492543),
  (-6.152602891550265e-17, 1.645755478153965),
  (4.875160526227061e-17, 1.681792830507429),
  (-1.0772487078934056e-17, 1.718619298122478),
  (1.685487290628973e-17, 1.7562521603732995),
  (1.01562190116415e-17, 1.7947090750031072),
  (1.790126907604513e-17, 1.8340080864093424),
  (-3.266924100901318e-17, 1.8741676341103),
  (-5.5450656186394274e-17, 1.9152065613971474),
  (4.578491527706009e-17, 1.9571441241754002),
];
Uint8List _expGridTable() {
  final data = ByteData(16 * _powers.length);
  for (final (j, (rest, h)) in _powers.indexed) {
    data
      ..setFloat64(16 * j, rest, Endian.little)
      ..setInt64(16 * j + 8, _bitsOf(h) - (j << 47), Endian.little);
  }
  return data.buffer.asUint8List();
}

// Interpolate (log(1+z)-z+z^2/2)/z^3 at the roots of T8 mapped to the
// largest |z| of all rows, 81/4096. Its integral form ∫ u²/(1+u*z) du on
// [0,1] gives an interpolation error bound of 2*(|z|/2)^8/(11*(1-|z|)^9).
const _logTerms = [
  0.3333333333333333,
  -0.24999999999999997,
  0.20000000000136012,
  -0.16666666666791347,
  0.14285712546807408,
  -0.12499998405989696,
  0.1111822463978298,
  -0.10006520773156155,
];
// The same with the roots of T7. log(x) itself needs no more: the bound
// 2*(|z|/2)^7/(10*(1-|z|)^8) times z² is far below 2^-53.
const _logShort = [
  0.3333333333333333,
  -0.25000000000065453,
  0.200000000000595,
  -0.16666665327796829,
  0.14285713068549968,
  -0.12506846445165004,
  0.11117335191185838,
];
// Interpolate (exp(r)-1-r)/r² at the roots of T5 on [-.0109,.0109],
// which contains log(2)/64. The error is below exp(.0109)*(.0109/2)^5/2520.
const _expTerms = [
  0.5,
  0.16666666666581323,
  0.041666666666559986,
  0.008333362430989848,
  0.0013888925260947679,
];

const _down = 9.332636185032189e-302; // 2^-1000
const _ln2High = 0.6931471803691238;
const _ln2Tail = 1.9082149292705877e-10;
// Divide [0.6796875,1.359375) into 32 intervals between odd multiples of
// 1/128 or 1/64 below and above one. A row has a centre c, a factor k of at
// most seven bits near 1/c, c*k-1 and -log(k) in two terms. One interval has
// c = k = 1. The high term is truncated to 36 bits. Its least significant
// bit is no smaller than 2^-41, so adding the high part of e*log(2) is
// exact. Both residuals use nearest binary64.
const _logStart = 0x3fe5c00000000000;
const _logRows = [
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
const _logTable = _Table('dartc:math.logarithms', [
  _ln2High,
  _ln2Tail,
  -0.5,
  ..._logTerms,
  ..._logShort,
  ..._logRows,
]);
const _expStep = _Table('dartc:math.expStep', [
  32 * 1.4426950408889634,
  6755399441055744.0,
  -_ln2High / 32,
  -_ln2Tail / 32,
  ..._expTerms,
]);

/// log and exp share the decomposition of ln(2). The high 32 bits
/// multiply exactly by every exponent used in binary64 range reduction.
final class _Exponent(final NumericFunction function) extends _Numbers {
  this : super(function.declaration, function.signature);
  _Real get _one => literal(1.0);
  _Real get _inf => literal(double.infinity);

  LirFunction build() {
    final x = real(entry.parameters.first);
    if (function == .power) {
      return finish(_power(x, real(entry.parameters.last)));
    }
    if (function == .logarithm) return finish(_logarithm(x));
    return finish(_exp(x));
  }

  _Real _logarithm(_Real x) {
    final special = program.block()..cold = true, normal = program.block(1);
    final input = add(CopyI64(x.bits));
    block.end = Branch(_normal(input), normal.edge([input]), special.edge());
    block = special;
    final a = x.absolute.bits;
    returnIf(earlier(_inf.bits, a), () => x);
    returnIf(not(a), () => literal(double.negativeInfinity));
    returnIf(negative(x.bits), () => literal(double.nan));
    returnIf(equal(a, _inf.bits), () => x);
    block.end = Jump(normal.edge([_rescaled(x)]));
    block = normal;
    final (base, delta, z, read) = _logTermsOf(normal.parameters.single);
    // Next to one the base is zero and the first sum is exact. In the
    // other rows |log(x)| exceeds 1/70 and z² is below 2^-10.
    final (h, l) = base.leadingSum(z);
    final s = z * z, series = z.steps(read(11, 18), s);
    final [half] = read(2, 3);
    return h + (l + delta).plusProduct(s, half.plusProduct(z, series));
  }

  /// The biased exponent of [x] without its sign.
  ValueId _binade(_Real x) =>
      add(ShiftRightI64(add(ShiftLeftI64(x.bits, word(1))), 53));

  /// Whether the double [encoding] is positive, normal and finite.
  ValueId _normal(ValueId encoding) =>
      earlier(block.offset(exponent(encoding), -1), word(2046));

  /// Extends the exponent field of a positive subnormal [x] below zero.
  ValueId _rescaled(_Real x) =>
      block.offset((x * literal(18014398509481984.0)).bits, -(54 << 52));

  /// log(x) in two terms.
  (_Real, _Real) _log(ValueId encoding) {
    final (base, delta, z, read) = _logTermsOf(encoding);
    final [half] = read(2, 3);
    final s = z * z, slope = half * z, square = half * s;
    // The base is zero or larger than z, so subtracting it from the sum is
    // exact. The rest holds the rounding errors of both additions.
    final sum = base + (z + square), rest = z - (sum - base) + square;
    // Keep all residuals through the final addition. The exponent can
    // also amplify errors in the quadratic term.
    final tail = slope
        .productError(z, square)
        .plusProduct(z * s, z.steps(read(3, 11), s));
    return sum.leadingSum(rest + delta + tail);
  }

  /// log(x) = base + delta + z - s/2 + z*s*cubic for s = z². With
  /// x = 2^e * m and m in the interval of a row, z = m*k-1. m-c has at
  /// most 46 bits and k seven, so the product is exact, and z is a multiple
  /// of 2^-59 below 81/4096 with at most 53 bits.
  (_Real, _Real, _Real, List<_Real> Function(int, int)) _logTermsOf(
    ValueId encoding,
  ) {
    final w = block.offset(encoding, -_logStart);
    final j = both(add(ShiftRightI64(w, 47)), word(31));
    final table = add(DataAddress(_logTable.symbol));
    final row = add(AddI64(table, add(MulI64(j, word(40)))));
    _Real read(ValueId from, int i) => real(add(LoadF64(from, 8 * i)));
    final centre = read(row, 18), factor = read(row, 19);
    final base = read(row, 20), high = read(row, 21), low = read(row, 22);
    final m = real(add(SubI64(encoding, both(w, word(-1 << 52)))));
    final z = base.plusProduct(m - centre, factor);
    final e = add(ShiftRightI64(w, 52, signed: true));
    final scale = convert(e);
    final head = read(table, 0), rest = read(table, 1);
    return (
      high.plusProduct(scale, head),
      low.plusProduct(scale, rest),
      z,
      (from, to) => [for (var i = from; i < to; i++) read(table, i)],
    );
  }

  /// Reduce x = (32*n+j)*log(2)/32 + r. With t = 2^(j/32) this returns
  /// 2^n * t * exp(r), and with [tail] the exponential of x + tail.
  _Real _exp(_Real x, [_Real? tail, ValueId? sign]) {
    final step = add(DataAddress(_expStep.symbol));
    _Real read(int i) => real(add(LoadF64(step, 8 * i)));
    final frequency = read(0), bias = read(1), head = read(2), rest = read(3);
    final rounded = bias.plusProduct(x, frequency);
    final q = rounded - bias;
    // |x| <= 746 gives |q| < 2^16. The biased encoding contains the
    // signed 17-bit integer.
    final count = add(CopyI64(rounded.bits));
    final row = add(
      AddI64(
        add(DataAddress(_expGrid)),
        add(MulI64(both(count, word(31)), word(16))),
      ),
    );
    final relative = real(add(LoadF64(row)));
    final units = add(MulI64(count, word(1 << 47)));
    var encoding = add(AddI64(add(LoadWord(row, .word, 8)), units));
    final central = x.plusProduct(q, head);
    final r = tail == null
        ? central.plusProduct(q, rest)
        : central + tail.plusProduct(q, rest);
    final s = r * r;
    final [a, b, c, d, e] = [for (var i = 4; i < 9; i++) read(i)];
    final low = (relative + r).plusProduct(s, a.plusProduct(b, r));
    final high = c.plusProduct(d, r).plusProduct(e, s);
    final change = low.plusProduct(s * s, high);
    // Below 512 neither the result nor its power of two leaves the
    // normal range. Only then is the last word below an exact encoding.
    returnIf(earlier(word(1022 + 9), _binade(x)), () {
      _Real signed(_Real value) =>
          sign == null ? value : real(either(sign, value.bits));
      final minus = negative(x.bits);
      returnIf(earlier(_inf.bits, x.absolute.bits), () => x);
      returnIf(
        earlier(
          select(minus, literal(746.0), literal(710.0)).bits,
          x.absolute.bits,
        ),
        () => signed(select(minus, literal(0.0), _inf)),
      );
      // Divide a large and multiply a small power into the normal range.
      final up = add(SelectI64(minus, word(1000 << 52), word(-(1000 << 52))));
      final near = real(add(CopyI64(add(AddI64(encoding, up)))));
      final back = select(minus, literal(_down), literal(1 / _down));
      return signed(near.plusProduct(near, change) * back);
    });
    if (sign != null) encoding = either(sign, encoding);
    final power = real(add(CopyI64(encoding)));
    return power.plusProduct(power, change);
  }

  /// The order of the exceptional cases is specified by dart:math.pow.
  _Real _power(_Real x, _Real y) {
    // A positive, normal and finite base and 2^-64 <= |y| < 2^64 need
    // neither the integral-exponent test nor a sign correction.
    final special = program.block()..cold = true;
    final next = program.block(), compute = program.block(2);
    final input = add(CopyI64(x.bits));
    block.end = Branch(_normal(input), next.edge(), special.edge());
    block = next;
    block.end = Branch(
      earlier(block.offset(_binade(y), -959), word(128)),
      compute.edge([input, word(0)]),
      special.edge(),
    );
    block = special;
    final a = x.absolute, b = y.absolute;
    returnIf(either(not(b.bits), equal(x.bits, _one.bits)), () => _one);
    returnIf(
      either(earlier(_inf.bits, a.bits), earlier(_inf.bits, b.bits)),
      () => literal(double.nan),
    );
    final unit = equal(a.bits, _one.bits);
    final positive = not(negative(y.bits));
    final grows = equal(earlier(_one.bits, a.bits), positive);
    returnIf(
      equal(b.bits, _inf.bits),
      () => select(unit, _one, select(grows, _inf, literal(0.0))),
    );

    // Bits below the units bit decide integrality. Above 2^53 all
    // representable integer exponents are even.
    final e = exponent(b.bits);
    final shift = add(SubI64(word(1075), e));
    final bit = add(ShiftLeftI64(word(1), shift));
    final m = either(fraction(b.bits), word(1 << 52));
    final range = earlier(shift, word(53));
    final integral = both(range, not(both(m, block.offset(bit, -1))));
    final odd = both(integral, not(not(both(m, bit))));
    final sign = both(x.bits, add(ShiftLeftI64(odd, word(63))));
    final infinite = equal(a.bits, _inf.bits);
    returnIf(
      either(infinite, not(a.bits)),
      () => real(
        either(
          sign,
          add(SelectI64(equal(infinite, positive), _inf.bits, word(0))),
        ),
      ),
    );
    final whole = either(integral, earlier(word(1075), e));
    returnIf(both(negative(x.bits), not(whole)), () => literal(double.nan));

    // For finite nonzero magnitudes, |log(a)| < 745. Off the unit
    // circle its minimum is at least 2^-53. These bounds settle the
    // result before a product could overflow or underflow.
    returnIf(
      either(unit, earlier(b.bits, word(959 << 52))),
      () => real(either(sign, _one.bits)),
    );
    returnIf(
      earlier(word(1087 << 52), b.bits),
      () => select(grows, _inf, literal(0.0)),
    );
    final subnormal = earlier(a.bits, word(1 << 52));
    final scaled = add(SelectI64(subnormal, _rescaled(a), a.bits));
    block.end = Jump(compute.edge([scaled, sign]));
    block = compute;
    final [base, signBit] = compute.parameters;
    final (hi, lo) = _log(base);
    final product = hi * y;
    return _exp(
      product,
      hi.productError(y, product).plusProduct(lo, y),
      signBit,
    );
  }
}
