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

/// log and exp share the decomposition of ln(2). The high 32 bits
/// multiply exactly by every exponent used in binary64 range reduction.
final class _Exponent(final NumericFunction function) extends _Numbers {
  this : super(function.declaration, function.signature);
  _Real get _ln2 => literal(0.6931471803691238);
  _Real get _ln2Mid => literal(1.9082149292705877e-10);
  _Real get _ln2Low => literal(1.1612227229362532e-26);
  _Real get _one => literal(1.0);
  _Real get _inf => literal(double.infinity);

  LirFunction build() {
    final x = real(entry.parameters.first);
    if (function == .power) {
      return finish(_power(x, real(entry.parameters.last)));
    }
    final a = x.absolute.bits;
    returnIf(earlier(_inf.bits, a), () => x);
    if (function == .exponential) return finish(_exp(x, literal(0.0), word(0)));
    returnIf(not(a), () => literal(double.negativeInfinity));
    returnIf(negative(x.bits), () => literal(double.nan));
    returnIf(equal(a, _inf.bits), () => x);
    return finish(_log(x).$1);
  }

  /// Positive finite x = m * 2^k, sqrt(1/2) <= m <= sqrt(2).
  /// For a = (m-1)/(m+1), |a| < 0.172 and log(m) = 2 atanh(a).
  /// After a^27 the absolute tail is bounded by 2 |a|^29/(29(1-a^2)).
  /// Track the leading terms' rounding errors through multiplication by y.
  (_Real, _Real) _log(_Real x) {
    final small = earlier(x.bits, word(1 << 52));
    final w = (x * select(small, literal(18014398509481984.0), _one)).bits;
    final mantissa = fraction(w);
    final below = earlier(word(0x6a09e667f3bcd), mantissa);
    final bias = add(SelectI64(small, word(1077), word(1023)));
    final exponentBits = add(SubI64(exponent(w), bias));
    final k = convert(add(AddI64(exponentBits, below)));
    final unit = scale(add(SubI64(word(1023), below)));
    final m = real(either(unit.bits, mantissa));
    final n = m - _one, d = m + _one;
    final a = n / d, p = a * d;
    final b = ((n - p) - a.productError(d, p) - a * (m - (d - _one))) / d;
    final s = a * a;
    final cubic = a * s;
    final e = a.productError(s, cubic) + a * a.productError(a, s);
    final three = literal(3.0);
    final lead = cubic / three;
    final t = lead * three;
    final residue = ((cubic - t) - lead.productError(three, t) + e) / three;
    final tail = s.polynomial([for (var i = 5; i <= 27; i += 2) 1.0 / i]);
    final two = literal(2.0);
    final correction = two * ((residue + b / (_one - s)) + cubic * s * tail);
    final (h, l) = (k * _ln2).sum(a * two);
    final (u, v) = h.sum(two * lead);
    return u.sum((l + v) + (correction + (k * _ln2Mid + k * _ln2Low)));
  }

  // Reduce x to r in [-ln(2)/2,ln(2)/2]. The exponential series
  // through degree 15 has remainder <= sqrt(2) * (ln(2)/2)^16 / 16!.
  _Real _exp(_Real x, _Real tail, ValueId sign) {
    _Real signed(_Real value) => real(either(sign, value.bits));
    final minus = negative(x.bits);
    final bound = select(minus, literal(746.0), literal(710.0));
    returnIf(
      earlier(bound.bits, x.absolute.bits),
      () => signed(select(minus, literal(0.0), _inf)),
    );
    final (q, n) = (x * literal(1.4426950408889634)).rounded();
    final (r, rl) = (x - q * _ln2).sum((tail - q * _ln2Mid) - q * _ln2Low);
    final (u, v) = _one.sum(r);
    var factorial = 1;
    final coefficients = <double>[];
    for (var i = 2; i <= 15; i++) {
      factorial *= i;
      coefficients.add(1.0 / factorial);
    }
    final z = r * r * r.polynomial(coefficients);
    final t = u + (v + (z + rl * (u + z)));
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
    final (hi, lo) = _log(a);
    final product = hi * y;
    return _exp(product, hi.productError(y, product) + lo * y, sign);
  }
}
