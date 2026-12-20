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
    final x = real(input), a = x.absolute;
    returnIf(
      not(earlier(a.bits, literal(double.infinity).bits)),
      () => literal(double.nan),
    );
    // Below 2^-27, 1-cos(x) < 2^-55. The sine and tangent change
    // x by less than 2^-55 of its magnitude. This also preserves -0.
    returnIf(
      earlier(a.bits, word(996 << 52)),
      () => select(equal(mode, word(1)), literal(1.0), x),
    );
    final (q, h, l) = _angle(a);
    final tangent = equal(mode, word(2));
    final phase = add(AddI64(q, mode));
    final odd = both(phase, word(1));
    final bit = add(ShiftRightI64(phase, 1));
    final invert = add(
      XorI64(both(bit, word(1)), both(not(mode), negative(input))),
    );
    _Real signed(_Real value) =>
        real(add(XorI64(value.bits, add(ShiftLeftI64(invert, word(63))))));

    final t = h * h;
    final sine = program.block(), cosine = program.block(2);
    // One series suffices except for tangent. Only the tangent path
    // uses the sine and its residual after evaluating the cosine.
    block.end = Branch(
      either(tangent, not(odd)),
      sine.edge(),
      cosine.edge([word(0), word(0)]),
    );
    block = sine;
    final ss = t.polynomial(_series(3, 17));
    final (s, sl) = h.sum(h * t * ss + l * (literal(1.0) - t * literal(0.5)));
    returnIf(not(tangent), () => signed(s));
    block.end = Jump(cosine.edge([s.bits, sl.bits]));

    block = cosine;
    final half = literal(0.5);
    final (u, v) = literal(1.0).sum(-(half * t));
    final cc = t.polynomial(_series(4, 18));
    final (c, cl) = u.sum(
      (v - (h * l + half * h.productError(h, t))) + t * t * cc,
    );
    returnIf(not(tangent), () => signed(c));

    final sin = real(cosine.parameters.first),
        low = real(cosine.parameters.last);
    final n = select(odd, -c, sin), nl = select(odd, -cl, low);
    final d = select(odd, sin, c), dl = select(odd, low, cl);
    final quotient = n / d;
    final p = quotient * d;
    final y =
        quotient +
        (((n - p) - quotient.productError(d, p)) + (nl - quotient * dl)) / d;
    return finish(select(negative(input), -y, y));
  }

  /// Factorial coefficients of like parity. In [-pi/4,pi/4] the
  /// first omitted terms are bounded by (pi/4)^19/19! and (pi/4)^20/20!.
  List<double> _series(int start, int end) {
    var factorial = 1;
    final values = <double>[];
    for (var i = 1; i <= end; i++) {
      factorial *= i;
      if (i >= start && (i - start).isEven) {
        values.add((i & 2 == 0 ? 1.0 : -1.0) / factorial);
      }
    }
    return values;
  }

  /// Return a quadrant and two terms of the distance to its axis.
  (ValueId, _Real, _Real) _angle(_Real x) {
    final reduce = program.block(),
        medium = program.block(),
        large = program.block();
    final done = program.block(3);
    block.end = Branch(
      earlier(literal(_pi / 4).bits, x.bits),
      reduce.edge(),
      done.edge([word(0), x.bits, word(0)]),
    );
    block = reduce;
    block.end = Branch(
      earlier(x.bits, word(1043 << 52)),
      medium.edge(),
      large.edge(),
    );
    block = medium;
    // The significant bits of q and of the first term of pi/2 fit
    // together in the significand. Subtract before combining lower terms.
    final (q, n) = (x * literal(0.6366197723675814)).rounded();
    final p = x - q * literal(1.570796325802803);
    final mid = literal(9.920935796805404e-10);
    final product = q * mid;
    final (h, l) = p.sum(-product);
    final error =
        q.productError(mid, product) + q * literal(1.6446256936324258e-26);
    final (r, s) = h.sum(l - error);
    block.end = Jump(done.edge([both(n, word(3)), r.bits, s.bits]));

    block = large;
    _wideAngle(x, done);
    block = done;
    final [quadrant, hi, lo] = done.parameters;
    return (quadrant, real(hi), real(lo));
  }

  /// Multiply the 53-bit significand by a window of 2/pi. Write
  /// x = m * 2^(e-52), B = 2^27. With k = floor(e/27) - 2, the
  /// remaining shift e - 52 - 27*k lies in [2,28]. Earlier digits
  /// contribute multiples of four. Eleven digits leave at least
  /// 11*27 - 54 - 28 = 215 places beyond the binary point.
  void _wideAngle(_Real x, WordBlock done) {
    const mask = (1 << 27) - 1;
    final e = block.offset(exponent(x.bits), -1023);
    final index = add(UnsignedDivideI64(e, word(27)));
    final shift = add(SubProductI64(block.offset(e, 2), index, word(27)));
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
    final halfPi = literal(_pi / 2);
    final p = h * halfPi;
    final err =
        h.productError(halfPi, p) + l * halfPi + h * literal(_piLow / 2);
    final (y, z) = p.sum(err);
    block.end = Jump(done.edge([both(n, word(3)), y.bits, z.bits]));
  }
}
