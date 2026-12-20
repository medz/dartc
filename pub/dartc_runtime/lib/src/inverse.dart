part of '../dartc_runtime.dart';

const _polar = (library: 'dartc:math', name: 'polar');
const _polarCall = CallSignature(doubles: {0, 1, 2}, returnsDouble: true);
const _angles = 'dartc:math.angles';
const _pi = 3.141592653589793;
const _piLow = 1.2246467991473532e-16;

// Nearest doubles and residuals of atan(k/4). The alternating series
// at 1/4 and 1/2 suffices, since atan(3/4) = pi/4 - atan(1/7).
Uint8List _angleTable() {
  const values = [
    0.0,
    0.0,
    0.24497866312686414,
    1.0698755618734451e-17,
    0.4636476090008061,
    2.2698777452961687e-17,
    0.6435011087932844,
    1.5834785051444286e-17,
    _pi / 4,
    _piLow / 4,
  ];
  final bytes = ByteData(8 * values.length);
  for (final (i, v) in values.indexed) {
    bytes.setFloat64(i * 8, v, Endian.little);
  }
  return bytes.buffer.asUint8List();
}

final class _Inverse(final NumericFunction function) extends _Numbers {
  this : super(function.declaration, function.signature);

  LirFunction build() {
    final x = real(entry.parameters.first);
    if (function == .arcTangent2) {
      return _angle(x, real(entry.parameters.last), literal(0.0));
    }
    final one = literal(1.0);
    if (function == .arcTangent) return _angle(x, one, literal(0.0));
    final a = x.absolute;
    returnIf(earlier(one.bits, a.bits), () => literal(double.nan));

    // d = sqrt(1-x²). Factor the radicand so a neighbor of either
    // endpoint retains its distance from the endpoint. The correction
    // to the angle is +/- |x| times the error in d.
    final d = ((one - x) * (one + x)).root;
    final p = x * x, q = d * d;
    final (n, e) = one.sum(-p);
    final err = (n - q) + (e - x.productError(x, p) - d.productError(d, q));
    final correction = a * (err / select(d.bits, d + d, one));
    return function == .arcCosine
        ? _angle(d, x, correction)
        : _angle(x, d, -correction);
  }

  LirFunction _angle(_Real y, _Real x, _Real correction) {
    final result = add(
      CallDirect(_polar, [
        y.bits,
        x.bits,
        correction.bits,
      ], signature: _polarCall),
    );
    return finish(real(result));
  }
}

LirFunction _polarService() => _Numbers(_polar, _polarCall)._direction();

extension on _Numbers {
  LirFunction _direction() {
    final [u, v, delta] = entry.parameters;
    final a = real(u).absolute, b = real(v).absolute;
    final inf = literal(double.infinity).bits;
    returnIf(
      either(earlier(inf, a.bits), earlier(inf, b.bits)),
      () => literal(double.nan),
    );
    final left = negative(v);
    final sign = both(u, word(0x8000000000000000));
    returnIf(
      not(a.bits),
      () =>
          real(either(sign, add(SelectI64(left, literal(_pi).bits, word(0))))),
    );

    final swap = earlier(b.bits, a.bits);
    final y = select(swap, b, a), x = select(swap, a, b);
    final (h, l) = _acute(y, x);
    final base = select(
      swap,
      literal(_pi / 2),
      select(left, literal(_pi), literal(0.0)),
    );
    final low = select(
      swap,
      literal(_piLow / 2),
      select(left, literal(_piLow), literal(0.0)),
    );
    final minus = add(XorI64(left, swap));
    final (s, e) = base.sum(select(minus, -h, h));
    final correction = select(left, -real(delta), real(delta));
    final angle = s + (e + (select(minus, -l, l) + (low + correction)));
    return finish(real(either(sign, angle.bits)));
  }

  /// The axes are folded to 0 <= y <= x. Select the nearest quarter
  /// to their ratio. The angle addition identity leaves |z| <= 1/8, so
  /// the first omitted term is at most (1/8)^21 / 21.
  (_Real, _Real) _acute(_Real y, _Real x) {
    final quotient = program.block(),
        compute = program.block(),
        done = program.block(2);
    block.end = Branch(
      equal(x.bits, y.bits),
      done.edge([literal(_pi / 4).bits, literal(_piLow / 4).bits]),
      quotient.edge(),
    );
    block = quotient;
    final t = y / x;
    // Below 2^-30 the cubic correction is less than 2^-60 of t.
    block.end = Branch(
      earlier(t.bits, word(993 << 52)),
      done.edge([t.bits, word(0)]),
      compute.edge(),
    );
    block = compute;
    final one = literal(1.0);
    final factor = select(
      earlier(x.bits, word(65 << 52)),
      scale(word(1087)),
      select(earlier(word(1980 << 52), x.bits), scale(word(959)), one),
    );
    final xs = x * factor, ys = y * factor;
    final v = t * xs, u = ((ys - v) - t.productError(xs, v)) / xs;
    final (k, index) = (literal(4.0) * t).rounded();
    final a = k * literal(0.25), p = t * a;
    final (d, dl) = one.sum(p);
    final n = t - a, z = n / d, zd = z * d;
    final err =
        ((n - zd) - z.productError(d, zd) - z * (dl + t.productError(a, p))) /
        d;
    final s = z * z;
    final at = add(
      AddI64(add(DataAddress(_angles)), add(ShiftLeftI64(index, word(4)))),
    );
    final high = real(add(LoadWord(at, .word)));
    final low = real(add(LoadWord(at, .word, 8)));
    final (h, l) = high.sum(z);
    final series = s.polynomial([
      for (var i = 1; i <= 9; i++) (i.isEven ? 1.0 : -1.0) / (2 * i + 1),
    ]);
    final (hi, lo) = h.sum(
      l + ((low + u / (one + t * t)) + err / (one + s) + z * s * series),
    );
    block.end = Jump(done.edge([hi.bits, lo.bits]));
    block = done;
    return (real(done.parameters.first), real(done.parameters.last));
  }
}
