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

// The lattice frequency, integer rounding bias and the negative
// step in four terms. Each of the first three pieces keeps 33
// significant bits so multiplying by the 20-bit index is exact.
const _lattice = _Table('dartc:math.lattice', [
  5.092958178940651,
  6755399441055744.0,
  -0.1963495408417657,
  -7.596375632879957e-12,
  -2.527832810888958e-22,
  -1.0598034575461124e-32,
]);

// The nine sines of k*pi/16 split at 26 significant bits.
// Compute with repeated half-angle square roots to 135 decimal places.
// Store half a turn and one more quadrant for the cosine.
// The high phase bit flips both signs and cancels in their ratio.
const _circle = 'dartc:math.circle';
Uint8List _circleTable() {
  const quadrant = [
    (0.0, 0.0),
    (0.19509031996130943, 2.0548188348648863e-9),
    (0.3826834261417389, 6.223350880126897e-9),
    (0.5555702298879623, 3.1316398834342372e-9),
    (0.7071067690849304, 1.210161710447897e-8),
    (0.8314696103334427, 1.969102549090507e-9),
    (0.9238795191049576, 1.3406329175561778e-8),
    (0.9807852655649185, 1.4838311931059775e-8),
    (1.0, 0.0),
  ];
  final data = ByteData(24 * 16);
  for (var i = 0; i < 24; i++) {
    final k = i & 15;
    final (h, l) = quadrant[k <= 8 ? k : 16 - k];
    final negative = i & 16 != 0;
    data
      ..setFloat64(16 * i, negative ? -h : h, Endian.little)
      ..setFloat64(16 * i + 8, negative ? -l : l, Endian.little);
  }
  return data.buffer.asUint8List();
}

// Interpolate (sin(r)/r-1)/s and (cos(r)-1)/s in s=r² at the four
// roots of T4 on [0,.01]. The series alternate with decreasing terms,
// giving error bounds of 2*(.01/4)^4 divided by 11! and by 10!.
const _sines = _Table('dartc:math.sines', [
  -0.16666666666666666,
  0.00833333333332707,
  -0.00019841269528154617,
  0.0000027552309243907654,
]);
const _cosines = _Table('dartc:math.cosines', [
  -0.5,
  0.04166666666659778,
  -0.0013888888544469368,
  0.000024796076411816044,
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
    final (k, high, l) = _angle(real(input), mode);
    final h = real(add(CopyI64(high.bits)));
    // Only cosine (mode 1) needs a quarter turn. Sine (0) and
    // tangent (2) both use the unshifted phase.
    final cosine = both(mode, word(1));
    final phase = add(AddI64(k, add(ShiftLeftI64(cosine, word(3)))));
    final index = add(ShiftLeftI64(both(phase, word(15)), word(4)));
    final row = add(AddI64(add(DataAddress(_circle)), index));
    _Real read(int offset) => real(add(LoadF64(row, offset)));
    final u = read(0), du = read(8), v = read(128), dv = read(136);

    final t = h * h;
    final square = t * t;
    // Split the sine at a 27-bit leading term. Every product of that
    // term with a 26-bit table entry is exact on both targets.
    final head = real(add(CopyI64(both(high.bits, word(-1 << 26)))));
    final ds = (h - head + l).plusProduct(
      h * t,
      t.balanced(_sines, square: square),
    );
    final dc = t * t.balanced(_cosines, square: square);
    // Rotate (v + dv, u + du) by (1 + dc, head + ds). Away from an
    // axis, |u| and |v| exceed .19 while |head| is below .1. At an axis
    // the missing term is zero. Both leading sums are therefore exact.
    final sineBase = u + du, cosineBase = v + dv;
    final (numerator, remainder) = u.leadingSum(v * head);
    final update = du
        .plusProduct(dv, head)
        .plusProduct(cosineBase, ds)
        .plusProduct(sineBase, dc);
    final correction = remainder + update;
    final n = numerator + correction;
    _Real signed(_Real y) {
      final sign = both(input, word(0x8000000000000000));
      return real(add(XorI64(y.bits, sign)));
    }

    returnIf(earlier(mode, word(2)), () {
      final y = select(cosine, n, signed(n));
      final flip = add(ShiftLeftI64(both(phase, word(16)), word(59)));
      return real(add(XorI64(y.bits, flip)));
    });

    // The tangent uses both rotated coordinates and their residuals.
    final nl = correction - (n - numerator);
    final p = u * head;
    final denominator = v - p;
    final low = (v - denominator) - p;
    final change = (dv - (du * head).plusProduct(sineBase, ds)).plusProduct(
      cosineBase,
      dc,
    );
    final (d, dl) = denominator.leadingSum(low + change);
    final inverse = literal(1.0) / d;
    final quotient = n * inverse;
    final error = n.minusProduct(quotient, d) + (nl - quotient * dl);
    return finish(signed(quotient.plusProduct(error, inverse)));
  }

  /// Return a grid index modulo 32 and the two terms of the distance
  /// from it. For x < 2^17, round(16*x/pi) fits in 20 bits. Either
  /// neighbour of a rounded tie leaves |r| < 0.1.
  (ValueId, _Real, _Real) _angle(_Real input, ValueId mode) {
    final x = input.absolute;
    final power = exponent(x.bits);
    final medium = program.block(), done = program.block(3);
    final outside = program.block()..cold = true;
    block.end = Branch(
      earlier(block.offset(power, -996), word(1040 - 996)),
      medium.edge(),
      outside.edge(),
    );
    block = medium;
    final table = add(DataAddress(_lattice.symbol));
    _Real read(int i) => real(add(LoadF64(table, i)));
    final frequency = read(0),
        bias = read(8),
        step = read(16),
        mid = read(24),
        low = read(32),
        tail = read(40);
    // The biased value already contains the five phase bits.
    final biased = bias.plusProduct(x, frequency);
    final q = biased - bias;
    final p = x.plusProduct(q, step);
    final product = q * mid;
    // Even if |p| < |product|, p is a multiple of ulp(product).
    // For q != 0, x and q*step are both well above the correction.
    // Cancellation is then exact and addition can lose only a low bit.
    final (h, l) = p.leadingSum(product);
    // h lies on a 2^-69 lattice for nonzero q. The third product
    // is below 2^-52, so cancellation with it preserves all bits.
    // Accumulate both residuals off the path to the next square.
    final (r, s) = h.leadingSum(q * low);
    final residual = l + s.plusProduct(q, tail);
    block.end = Jump(done.edge([biased.bits, r.bits, residual.bits]));

    block = outside;
    // Below 2^-27, 1-cos(x) < 2^-55. The sine and tangent change
    // x by less than 2^-55 of its magnitude. This also preserves -0.
    returnIf(
      earlier(power, word(996)),
      () => select(equal(mode, word(1)), literal(1.0), input),
    );
    returnIf(equal(power, word(2047)), () => literal(double.nan));
    _wideAngle(x, power, done);
    block = done;
    final [phase, hi, lo] = done.parameters;
    return (phase, real(hi), real(lo));
  }

  /// Multiply the 53-bit significand by a window of 2/pi. Write
  /// x = m * 2^(e-52), B = 2^27. With k = floor(e/27) - 2, the
  /// shift for 16*x/pi is e + 3 - 52 - 27*k in [5,31]. Earlier digits
  /// contribute multiples of 32. Eleven digits leave at least
  /// 11*27 - 54 - 31 = 212 places beyond the binary point.
  void _wideAngle(_Real x, ValueId power, WordBlock done) {
    const mask = (1 << 27) - 1;
    final e = block.offset(power, -1023);
    final index = add(UnsignedDivideI64(e, word(27)));
    final shift = add(SubProductI64(block.offset(e, 5), index, word(27)));
    final m = either(fraction(x.bits), word(1 << 52));
    final a = both(m, word(mask)), b = add(ShiftRightI64(m, 27));
    final base = add(
      AddI64(add(DataAddress(_reciprocal)), add(ShiftLeftI64(index, word(2)))),
    );
    final loop = program.block(5), head = program.block();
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
    final bits = add(SubI64(word(54), shift));
    final unit = add(ShiftLeftI64(word(1), bits));
    final centered = add(AddI64(prefix, add(ShiftRightI64(unit, 1))));
    final n = add(UnsignedDivideI64(centered, unit));
    final integral = add(SubProductI64(prefix, n, unit));
    final (r, delta) = convert(integral).sum(u);
    final factor = scale(add(SubI64(word(1023), bits)));
    final (h, l) = (r * factor).sum((delta + v) * factor);
    final step = literal(_pi / 16);
    final p = h * step;
    final err = h.productError(step, p) + l * step + h * literal(_piLow / 16);
    final (y, z) = p.sum(err);
    block.end = Jump(done.edge([n, y.bits, z.bits]));
  }
}
