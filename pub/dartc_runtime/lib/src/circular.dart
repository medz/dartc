part of '../dartc_runtime.dart';

const _trig = (library: 'dartc:math', name: 'circular');
const _trigCall = CallSignature(doubles: {0}, returnsDouble: true);
const _reciprocal = 'dartc:math.reciprocal';

/// Fractional digits of 2/pi in base 2^27, preceded by two zero digits.
/// Generated from pi = 16 atan(1/5) - 4 atan(1/239) by summing the
/// alternating series with 530 decimal places, then extracting 27 bits
/// at a time. The last requested index is floor(1023/27) + 11 = 48.
Uint8List _reciprocalTable() {
  const digits = [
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
  final data = ByteData(digits.length * 4);
  for (final (i, n) in digits.indexed) {
    data.setUint32(i * 4, n, Endian.little);
  }
  return data.buffer.asUint8List();
}

// Rows for steps of pi/2 and pi/4: the frequency and the negative step
// in three terms. The first two keep 37 significant bits, so their
// products with a 16-bit count are exact. The rounding bias follows.
const _steps = _Table('dartc:math.steps', [
  0.6366197723675814,
  -1.5707963267923333,
  -2.5633441515839558e-12,
  -1.0562999066987428e-23,
  1.2732395447351628,
  -0.7853981633961666,
  -1.2816720757919779e-12,
  -5.281499533493714e-24,
  6755399441055744.0,
]);
const _stepBytes = 32;

// Interpolate (sin(r)/r-1+s/6)/s² and (cos(r)-1+s/2)/s² in s=r² at the
// roots of T6 on [0,.6174], which contains (pi/4)². The series alternate
// with decreasing terms, so the error is below 2*(.6174/4)^6 divided by
// 17! and by 16!.
const _sines = [
  0.008333333333333333,
  -0.0001984126984126896,
  2.7557319222319707e-06,
  -2.505210723358984e-08,
  1.6058683819279562e-10,
  -7.595269958341658e-13,
];
const _cosines = [
  0.041666666666666664,
  -0.001388888888888739,
  2.480158729875654e-05,
  -2.7557317266987467e-07,
  2.087614528041994e-09,
  -1.1382561273542965e-11,
];

/// The sine of r + l after each number of quarter turns. A row holds
/// b0, b1, t0, t1, the leading coefficient and the six others in
/// b + m*(leading + s*(others)) + (t0+t1*r)*l, with b = b0+b1*r and m = s*b.
/// b is r or 1 with the sign of the quadrant, so nothing depends on it.
/// One unused value keeps pairs in all rows within 16 bytes.
const _quadrants = 'dartc:math.quadrants';
const _quadrantBytes = 96;
Uint8List _quadrantTable() => _Table(_quadrants, [
  for (final sign in const [1.0, -1.0]) ...[
    ...[0.0, sign, sign, 0.0, -1 / 6, ..._sines, 0.0],
    ...[sign, 0.0, 0.0, -sign, -1 / 2, ..._cosines, 0.0],
  ],
]).bytes();

// Interpolate (tan(r)/r-1)/s in s=r² at the roots of T9 on [0,.1545],
// which contains (pi/8)². The k-th coefficient of the series is below
// (4/pi²)^(k+1), so the error is below 2*(.1545/4)^9*(.406^10)/(1-.063).
const _tangents = _Table('dartc:math.tangents', [
  0.33333333333333337,
  0.1333333333332817,
  0.05396825397715423,
  0.02186948794660502,
  0.008863255046634133,
  0.003591766339649573,
  0.0014597497165776316,
  0.0005655977079464116,
  0.00031908800795915805,
]);

/// tan(r + k*pi/4) = (a+b*t)/(c+d*t) for t = tan(r), in rows of k modulo 4.
const _octants = _Table('dartc:math.octants', [
  ...[0, 1, 1, 0],
  ...[1, 1, 1, -1],
  ...[-1, 0, 0, 1],
  ...[-1, 1, 1, 1],
]);

LirFunction _trigonometric(
  NumericFunction function,
  Declaration target,
  int mode,
) {
  final f = WordBuilder(function.declaration);
  final b = f.block(1);
  b.end = Return(
    b.add(
      CallDirect(target, [
        b.parameters.single,
        b.number(mode),
      ], signature: _trigCall),
    ),
  );
  return f.finish(signature: function.signature);
}

LirFunction _circularService() =>
    _Numbers(_trig, _trigCall, words: 1)._circularBody();

extension on _Numbers {
  LirFunction _circularBody() {
    final [input, mode] = entry.parameters;
    final (count, r, l) = _angle(real(input), mode);
    final s = r * r;
    returnIf(earlier(mode, word(_stepBytes)), () {
      // Cosine (mode 1) is one quarter turn ahead.
      final (w, low) = _quadrant(add(AddI64(count, mode)), r, l, s);
      return w + low;
    });

    // Neither sum needs normalizing. The quotient differs from n/d by
    // the relative size of the low terms, so its residual keeps enough
    // bits to correct the three roundings before it.
    final low = l.plusProduct(r * s, s.balanced(_tangents));
    final offset = add(MulI64(both(count, word(3)), word(32)));
    final row = add(AddI64(add(DataAddress(_octants.symbol)), offset));
    (_Real, _Real) side(int at) {
      final slope = real(add(LoadF64(row, at + 8)));
      final base = real(add(LoadF64(row, at)));
      // The slope is a unit or zero, so its products are exact.
      final h = base.plusProduct(slope, r);
      final e = (base - h).plusProduct(slope, r);
      return (h, e.plusProduct(slope, low));
    }

    final (n, nl) = side(0);
    final (d, dl) = side(16);
    final inverse = literal(1.0) / (d + dl);
    final quotient = (n + nl) * inverse;
    final error = n.minusProduct(quotient, d) + (nl - quotient * dl);
    return finish(quotient.plusProduct(error, inverse));
  }

  /// The two unnormalized terms of a sine in the quadrant [phase].
  (_Real, _Real) _quadrant(ValueId phase, _Real r, _Real l, _Real s) {
    final offset = add(MulI64(both(phase, word(3)), word(_quadrantBytes)));
    final row = add(AddI64(add(DataAddress(_quadrants)), offset));
    _Real read(int i) => real(add(LoadF64(row, 8 * i)));
    final b0 = read(0), b1 = read(1), t0 = read(2), t1 = read(3);
    final b = b0.plusProduct(b1, r);
    final m = s * b;
    final (w, e) = b.leadingSum(m * read(4));
    final tail = l * t0.plusProduct(t1, r);
    final rest = s.estrin([for (var i = 5; i < 11; i++) read(i)]);
    return (w, (e + tail).plusProduct(m * s, rest));
  }

  /// Return the number of steps modulo 4 and the two terms of the rest.
  /// The high bits of [mode] select the row, pi/4 only for the tangent.
  /// For x < 2^15 the count fits in 16 bits. Either neighbour of a
  /// rounded tie leaves |r| below .7857 or half of it.
  (ValueId, _Real, _Real) _angle(_Real x, ValueId mode) {
    final power = add(ShiftRightI64(add(ShiftLeftI64(x.bits, word(1))), 53));
    final medium = program.block(), done = program.block(3);
    final outside = program.block()..cold = true;
    block.end = Branch(
      earlier(block.offset(power, -996), word(1038 - 996)),
      medium.edge(),
      outside.edge(),
    );
    block = medium;
    final table = add(DataAddress(_steps.symbol));
    final bias = real(add(LoadF64(table, 2 * _stepBytes)));
    final row = add(AddI64(table, both(mode, word(_stepBytes))));
    _Real read(int i) => real(add(LoadF64(row, 8 * i)));
    final frequency = read(0), step = read(1), mid = read(2), low = read(3);
    // The biased value already contains the two quadrant bits.
    final biased = bias.plusProduct(x, frequency);
    final q = biased - bias;
    // For q != 0, x and q*step are multiples of 2^-53 with a difference
    // below one. Cancellation is exact. Even if |p| < |product|, p is
    // a multiple of ulp(product), so only the third term is rounded.
    // It is below 2^-59, and no x in this range has |r| < 2^-61.
    final p = x.plusProduct(q, step);
    final (r, l) = p.leadingSum(q * mid);
    block.end = Jump(
      done.edge([biased.bits, r.bits, l.plusProduct(q, low).bits]),
    );

    block = outside;
    // Below 2^-27, 1-cos(x) < 2^-55. The sine and tangent change
    // x by less than 2^-55 of its magnitude. This also preserves -0.
    returnIf(
      earlier(power, word(996)),
      () => select(equal(mode, word(1)), literal(1.0), x),
    );
    returnIf(equal(power, word(2047)), () => literal(double.nan));
    _wideAngle(x, power, equal(mode, word(_stepBytes)), done);
    block = done;
    final [phase, hi, lo] = done.parameters;
    return (phase, real(hi), real(lo));
  }

  /// Multiply the 53-bit significand by a window of 2/pi. Write
  /// x = m * 2^(e-52), B = 2^27. With k = floor(e/27) - 2, the
  /// shift for 2*x/pi is e - 52 - 27*k in [2,28]. Earlier digits
  /// contribute multiples of 4. Eleven digits leave at least
  /// 11*27 - 54 - 28 = 215 places beyond the binary point. A [half]
  /// step moves the point by one bit.
  void _wideAngle(_Real x, ValueId power, ValueId half, WordBlock done) {
    const mask = (1 << 27) - 1;
    final e = block.offset(power, -1023);
    final index = add(UnsignedDivideI64(e, word(27)));
    final shift = add(SubProductI64(block.offset(e, 2), index, word(27)));
    final m = either(fraction(x.bits), word(1 << 52));
    final a = both(m, word(mask)), b = add(ShiftRightI64(m, 27));
    final base = add(
      AddI64(add(DataAddress(_reciprocal)), add(ShiftLeftI64(index, word(2)))),
    );
    final loop = follow(5), head = follow();
    block.end = Jump(
      loop.edge([
        block.offset(base, 40),
        word(0),
        add(LoadWord(base, .word32, 44)),
        word(0),
        word(0),
      ]),
    );
    block = loop;
    final [at, carry, next, tail, low] = loop.parameters;
    final limb = add(LoadWord(at, .word32));
    (ValueId, ValueId) multiply(
      ValueId digit,
      ValueId following,
      ValueId extra,
    ) {
      final x = add(MulI64(a, digit)), y = add(MulI64(b, following));
      final p = add(AddI64(add(AddI64(x, y)), extra));
      return (both(p, word(mask)), add(ShiftRightI64(p, 27)));
    }

    final (digit, high) = multiply(limb, next, carry);
    final (s, t) = convert(digit).sum(real(tail));
    final inv = literal(1.0 / (1 << 27));
    final u = s * inv, v = (t + real(low)) * inv;
    block.end = Branch(
      earlier(block.offset(base, 8), at),
      loop.edge([block.offset(at, -4), high, limb, u.bits, v.bits]),
      head.edge(),
    );
    block = head;
    final d = add(LoadWord(base, .word32, 4));
    final (second, extra) = multiply(d, limb, high);
    final (first, _) = multiply(add(LoadWord(base, .word32)), d, extra);
    final prefix = add(AddI64(add(ShiftLeftI64(first, word(27))), second));
    final bits = add(SubI64(add(SubI64(word(54), shift)), half));
    final unit = add(ShiftLeftI64(word(1), bits));
    final centered = add(AddI64(prefix, add(ShiftRightI64(unit, 1))));
    final n = add(UnsignedDivideI64(centered, unit));
    final integral = add(SubProductI64(prefix, n, unit));
    final (r, delta) = convert(integral).sum(u);
    final factor = scale(add(SubI64(word(1023), bits)));
    final (h, l) = (r * factor).sum((delta + v) * factor);
    final step = select(half, literal(_pi / 4), literal(_pi / 2));
    final rest = select(half, literal(_piLow / 4), literal(_piLow / 2));
    final p = h * step;
    final err = h.productError(step, p) + l * step + h * rest;
    final (y, z) = p.sum(err);
    // The product used the magnitude. Reflect the count and its rest.
    final left = negative(x.bits);
    final count = add(SelectI64(left, add(SubI64(word(0), n)), n));
    block.end = Jump(
      done.edge([count, select(left, -y, y).bits, select(left, -z, z).bits]),
    );
  }
}
