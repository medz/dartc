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

// For j = round(32*(m-1)), k = round(64/(1+j/32)). The high part of
// log(64/k) (or log(32/k) from j=12) is truncated to 36 bits. Its
// least significant bit is no smaller than 2^-41, so adding the high
// part of e*log(2) is exact. Both residuals use nearest binary64.
const _logGrid = 'dartc:math.logGrid';
Uint8List _logarithms() {
  const rows = [
    (64, 0.0, 0.0),
    (62, 0.03174869831400429, 5.760144989774553e-13),
    (60, 0.06453852113736502, 2.0614806739842207e-13),
    (59, 0.08134563945350237, 4.500339801081631e-13),
    (57, 0.11583181552487076, 2.509424976252708e-13),
    (55, 0.15154989812435815, 2.842786732663313e-12),
    (54, 0.1698990367949591, 4.383710744723666e-13),
    (53, 0.18859116980456747, 2.9825512123400326e-12),
    (51, 0.22705745063285576, 2.4903230623768357e-12),
    (50, 0.24686007792843156, 3.0942329426396442e-12),
    (49, 0.2670627852421603, 6.884929735995119e-12),
    (48, 0.2876820724486606, 3.120307882315167e-12),
    (47, -0.3844116989057511, -4.580930611560082e-12),
    (46, -0.36290549368277425, -6.5942036735508935e-12),
    (45, -0.3409265869704541, -1.3912841212197566e-13),
    (44, -0.318453731117188, -1.3466166213472197e-12),
    (43, -0.2954642128897831, -4.052791994134298e-12),
    (42, -0.271933715477644, -5.997758629252121e-12),
    (41, -0.24783616390413954, -4.4171755371315547e-13),
    (40, -0.22314355131311459, -1.0951704113708883e-12),
    (39, -0.1978257433293038, -6.160755775588723e-13),
    (39, -0.1978257433293038, -6.160755775588723e-13),
    (38, -0.17185025692378986, -2.869365384689896e-12),
    (37, -0.1451820098409371, -3.560798793723432e-12),
    (37, -0.1451820098409371, -3.560798793723432e-12),
    (36, -0.11778303565552051, -8.629474042969438e-13),
    (35, -0.08961215868839645, -1.2906843504650421e-12),
    (35, -0.08961215868839645, -1.2906843504650421e-12),
    (34, -0.06062462181580486, -6.299848199383311e-13),
    (34, -0.06062462181580486, -6.299848199383311e-13),
    (33, -0.03077165866670839, -4.529814257790929e-14),
    (33, -0.03077165866670839, -4.529814257790929e-14),
    (32, 0.0, 0.0),
  ];
  final data = ByteData(24 * rows.length);
  for (final (i, (k, hi, lo)) in rows.indexed) {
    data
      ..setInt64(i * 24, k, Endian.little)
      ..setFloat64(i * 24 + 8, hi, Endian.little)
      ..setFloat64(i * 24 + 16, lo, Endian.little);
  }
  return data.buffer.asUint8List();
}

// 2^(j/32) and its residual, j in [0,31]. Use 148 decimal places
// for the real-valued powers and logarithms before splitting.
const _expGrid = _Table('dartc:math.expGrid', [
  1.0,
  0.0,
  1.0218971486541166,
  5.109225028973444e-17,
  1.0442737824274138,
  8.551889705537965e-17,
  1.0671404006768237,
  -7.899853966841582e-17,
  1.0905077326652577,
  -3.046782079812471e-17,
  1.1143867425958924,
  1.0410278456845571e-16,
  1.1387886347566916,
  8.912812676025408e-17,
  1.1637248587775775,
  3.8292048369240935e-17,
  1.189207115002721,
  3.982015231465646e-17,
  1.215247359980469,
  -7.712630692681488e-17,
  1.241857812073484,
  4.658027591836937e-17,
  1.2690509571917332,
  2.667932131342186e-18,
  1.2968395546510096,
  2.5382502794888315e-17,
  1.3252366431597413,
  -2.8587312100388614e-17,
  1.3542555469368927,
  7.70094837980299e-17,
  1.383909881963832,
  -6.770511658794786e-17,
  1.4142135623730951,
  -9.667293313452913e-17,
  1.4451808069770467,
  -3.0237581349939873e-17,
  1.4768261459394993,
  -3.483994556892796e-17,
  1.5091644275934228,
  -1.016455327754295e-16,
  1.5422108254079407,
  7.949834809697621e-17,
  1.5759808451078865,
  -1.0136916471278304e-17,
  1.6104903319492543,
  2.4707192569797888e-17,
  1.645755478153965,
  -1.0125679913674773e-16,
  1.681792830507429,
  8.199010020581497e-17,
  1.718619298122478,
  -1.851380418263111e-17,
  1.7562521603732995,
  2.960140695448873e-17,
  1.7947090750031072,
  1.8227458427912087e-17,
  1.8340080864093424,
  3.283107224245627e-17,
  1.8741676341103,
  -6.122763413004143e-17,
  1.9152065613971474,
  -1.0619946056195963e-16,
  1.9571441241754002,
  8.960767791036668e-17,
]);

// Interpolate (log(1+z)-z+z^2/2)/z^3 at the roots of T8 mapped to
// [-3/128,3/128]. Its integral form ∫ u²/(1+u*z) du on [0,1] gives
// an interpolation error bound of 2*(3/256)^8/(11*(1-3/128)^9).
const _logTerms = _Table('dartc:math.logTerms', [
  0.33333333333333326,
  -0.24999999999999994,
  0.2000000000037706,
  -0.16666666667012311,
  0.14285710853883266,
  -0.12499996854120707,
  0.11121105068868757,
  -0.10009161204009163,
]);
const _expTerms = _Table('dartc:math.expTerms', [
  1 / 2,
  1 / 6,
  1 / 24,
  1 / 120,
  1 / 720,
  1 / 5040,
  1 / 40320,
  1 / 362880,
]);

const _ln2High = 0.6931471803691238;
const _ln2Tail = 1.9082149292705877e-10;
const _logStep = _Table('dartc:math.logStep', [_ln2High, _ln2Tail]);
const _expStep = _Table('dartc:math.expStep', [
  32 * 1.4426950408889634,
  6755399441055744.0,
  -_ln2High / 32,
  -_ln2Tail / 32,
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
    if (function == .logarithm) return finish(_log(x).$1);
    returnIf(earlier(_inf.bits, x.absolute.bits), () => x);
    return finish(_exp(x));
  }

  /// For the normalized significand m, the integer k in the nearest
  /// row gives z = m*k/64-1. At both endpoints of every bin,
  /// |m*k-64| <= 95/64. Thus the signed difference fits in 53 bits
  /// and z is exact. log(x) = e*log(2) + log(64/k) + log(1+z).
  (_Real, _Real) _log(_Real x) {
    // Subtract the bias in the integer encoding. The signed high 12
    // bits hold the unbiased exponent, including for subnormals.
    final special = program.block(), normal = program.block(1);
    final biased = block.offset(x.bits, -(1023 << 52));
    final regular = earlier(block.offset(x.bits, -(1 << 52)), word(2046 << 52));
    block.end = Branch(regular, normal.edge([biased]), special.edge());
    block = special;
    if (function == .logarithm) {
      final a = x.absolute.bits;
      returnIf(earlier(_inf.bits, a), () => x);
      returnIf(not(a), () => literal(double.negativeInfinity));
      returnIf(negative(x.bits), () => literal(double.nan));
      returnIf(equal(a, _inf.bits), () => x);
    }
    final scaled = x * literal(18014398509481984.0);
    block.end = Jump(normal.edge([block.offset(scaled.bits, -(1077 << 52))]));
    block = normal;
    final w = normal.parameters.single;
    final mantissa = fraction(w);
    final j = add(ShiftRightI64(block.offset(mantissa, 1 << 46), 47));
    final row = add(
      AddI64(add(DataAddress(_logGrid)), add(MulI64(j, word(24)))),
    );
    final k = add(LoadWord(row, .word));
    final high = real(add(LoadF64(row, 8))), low = real(add(LoadF64(row, 16)));
    final e = add(ShiftRightI64(w, 52, signed: true));
    final scale = convert(add(AddI64(e, earlier(word(11), j))));
    final significand = either(mantissa, word(1 << 52));
    final product = add(MulI64(significand, k));
    final z =
        convert(block.offset(product, -(1 << 58))) * literal(1.0 / (1 << 58));
    final s = z * z;
    final cubic = z * s * z.balanced(_logTerms, square: s);
    final step = add(DataAddress(_logStep.symbol));
    final base = high.plusProduct(scale, real(add(LoadF64(step))));
    final delta = low.plusProduct(scale, real(add(LoadF64(step, 8))));
    final (h, l) = base.leadingSum(z);
    final half = literal(-0.5);
    final (p, v) = h.leadingSum(half * s);
    // Keep both residuals through the final addition. In pow the
    // exponent can also amplify errors in the quadratic term.
    final tail = cubic.plusProduct(half, z.productError(z, s));
    return p.leadingSum((l + v) + (delta + tail));
  }

  // Reduce x = (32*n+j)*log(2)/32 + r. With |r| < .011 the
  // degree-nine exponential series has error < exp(.011)*.011^10/10!.
  _Real _exp(_Real x, [_Real? tail, ValueId? sign]) {
    _Real signed(_Real value) =>
        sign == null ? value : real(either(sign, value.bits));
    final minus = negative(x.bits);
    final bound = select(minus, literal(746.0), literal(710.0));
    returnIf(
      earlier(bound.bits, x.absolute.bits),
      () => signed(select(minus, literal(0.0), _inf)),
    );
    final step = add(DataAddress(_expStep.symbol));
    _Real read(int offset) => real(add(LoadF64(step, offset)));
    final frequency = read(0), bias = read(8), head = read(16), rest = read(24);
    final rounded = x * frequency + bias;
    final q = rounded - bias;
    // |x| <= 746 gives |q| < 2^16. The biased encoding contains the
    // signed 17-bit integer. Split it into a row and an exponent.
    final count = rounded.bits;
    final n = add(
      ShiftRightI64(add(ShiftLeftI64(count, word(47))), 52, signed: true),
    );
    final offset = add(ShiftLeftI64(both(count, word(31)), word(4)));
    final row = add(AddI64(add(DataAddress(_expGrid.symbol)), offset));
    final h = real(add(LoadF64(row))), l = real(add(LoadF64(row, 8)));
    final central = x.plusProduct(q, head);
    final r = tail == null
        ? central.plusProduct(q, rest)
        : central + tail.plusProduct(q, rest);
    final square = r * r;
    final z = square * r.balanced(_expTerms, square: square);
    final t = h + l.plusProduct(h, z).plusProduct(h, r);
    returnIf(
      add(SignedLessI64(word(1023), n)),
      () => signed((t + t) * scale(word(2046))),
    );
    returnIf(
      add(SignedLessI64(n, word(-1022))),
      () => signed(t * scale(block.offset(n, 1077)) * scale(word(969))),
    );
    return signed(t * scale(block.offset(n, 1023)));
  }

  /// The order of the exceptional cases is specified by dart:math.pow.
  _Real _power(_Real x, _Real y) {
    final b = y.absolute;
    // A positive, finite base and 2^-64 <= |y| < 2^64 need neither
    // the integral-exponent test nor a sign correction.
    final positiveBase = earlier(
      block.offset(x.bits, -1),
      word(0x7fefffffffffffff),
    );
    final bounded = earlier(
      block.offset(b.bits, -(959 << 52)),
      word(128 << 52),
    );
    final special = program.block(), compute = program.block(2);
    block.end = Branch(
      both(positiveBase, bounded),
      compute.edge([x.bits, word(0)]),
      special.edge(),
    );
    block = special;
    final a = x.absolute;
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
    block.end = Jump(compute.edge([a.bits, sign]));
    block = compute;
    final [magnitude, signBit] = compute.parameters;
    final (hi, lo) = _log(real(magnitude));
    final product = hi * y;
    return _exp(
      product,
      hi.productError(y, product).plusProduct(lo, y),
      signBit,
    );
  }
}
