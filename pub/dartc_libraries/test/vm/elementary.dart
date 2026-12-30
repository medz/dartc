import 'dart:typed_data';

import 'package:dartc_libraries/math/math.dart';
import 'package:test/test.dart';

/// Numbers with [_places] bits after the point, enough for any double and for
/// the angle that the largest one leaves.
const _places = 1400;
final _one = BigInt.one << _places;
final _ln2 = _artanh(_one, BigInt.from(3) * _one) << 1;
final _half = _machin() >> 1;

final _double = Float64List(1);
final _bits = _double.buffer.asInt64List();

int _bitsOf(double value) {
  _double[0] = value;
  return _bits[0];
}

double _fromBits(int bits) {
  _bits[0] = bits;
  return _double[0];
}

BigInt _times(BigInt a, BigInt b) => (a * b) >> _places;
BigInt _over(BigInt a, BigInt b) => (a << _places) ~/ b;

BigInt _exact(double value) {
  final bits = _bitsOf(value), exponent = bits >>> 52 & 2047;
  final digits = bits & (1 << 52) - 1 | (exponent == 0 ? 0 : 1 << 52);
  final shift = _places - 1075 + (exponent == 0 ? 1 : exponent);
  final magnitude = BigInt.from(digits) << shift;
  return value < 0 ? -magnitude : magnitude;
}

/// The sum of [term] and what [next] makes of each term with its number.
BigInt _series(BigInt term, BigInt Function(BigInt, int) next) {
  var sum = BigInt.zero;
  for (var i = 1; term != BigInt.zero && term != -BigInt.one; i++) {
    sum += term;
    term = next(term, i);
  }
  return sum;
}

/// t + t^3/3 + t^5/5 … for t = a/b.
BigInt _artanh(BigInt a, BigInt b, {int sign = 1}) {
  final t = _over(a, b), square = _times(t, t) * BigInt.from(sign);
  var power = t;
  return _series(t, (_, i) {
    power = _times(power, square);
    return power ~/ BigInt.from(2 * i + 1);
  });
}

BigInt _machin() {
  BigInt part(int of) => _artanh(_one, BigInt.from(of) * _one, sign: -1);
  return part(5) * BigInt.from(16) - part(239) * BigInt.from(4);
}

BigInt _exp(BigInt x) {
  final count = _over(x, _ln2) >> _places, rest = x - count * _ln2;
  final sum = _series(_one, (term, i) => _times(term, rest) ~/ BigInt.from(i));
  return count.isNegative ? sum >> -count.toInt() : sum << count.toInt();
}

BigInt _log(BigInt x) {
  final shift = x.bitLength - 1 - _places;
  final m = shift < 0 ? x << -shift : x >> shift;
  return (_artanh(m - _one, m + _one) << 1) + _ln2 * BigInt.from(shift);
}

/// The sine and the cosine.
(BigInt, BigInt) _turn(BigInt x) {
  final count = _over(x, _half) >> _places, rest = x - count * _half;
  final square = -_times(rest, rest);
  BigInt part(BigInt first, int odd) => _series(
    first,
    (term, i) =>
        _times(term, square) ~/ BigInt.from((2 * i + odd) * (2 * i - 1 + odd)),
  );
  final s = part(rest, 1), c = part(_one, 0);
  return switch ((count & BigInt.from(3)).toInt()) {
    0 => (s, c),
    1 => (c, -s),
    2 => (-s, -c),
    _ => (-c, s),
  };
}

BigInt _root(BigInt x) {
  final square = x << _places;
  var root = BigInt.one << (square.bitLength + 1) ~/ 2;
  while (true) {
    final next = (root + square ~/ root) >> 1;
    if (next >= root) return root;
    root = next;
  }
}

BigInt _angle(BigInt y, BigInt x) {
  if (x.isNegative) {
    final rest = (_half << 1) - _angle(y.abs(), -x);
    return y.isNegative ? -rest : rest;
  }
  // Half of the angle has the tangent y/(r+x).
  var up = y, right = x;
  for (var i = 0; i < 4; i++) {
    right += _root(_times(up, up) + _times(right, right));
  }
  return _artanh(up, right, sign: -1) << 4;
}

final _random = Random(1);

/// A number of either sign with an exponent between the bounds.
double _number(int low, int high) {
  final exponent = 1023 + low + _random.nextInt(high - low);
  final digits = _random.nextInt(1 << 26) << 26 | _random.nextInt(1 << 26);
  final value = _fromBits(exponent << 52 | digits);
  return _random.nextBool() ? value : -value;
}

/// Checks that [result] is less than [percent] of a unit in its last place from
/// [exact].
void _checkClose(
  double result,
  BigInt exact,
  String call, {
  int percent = 100,
}) {
  final exponent = max(_bitsOf(result) >>> 52 & 2047, 1);
  final unit = BigInt.one << _places - 1075 + exponent;
  final error = (_exact(result) - exact).abs() * BigInt.from(100);
  expect(error < unit * BigInt.from(percent), isTrue, reason: call);
}

void _checkErrors() {
  for (var i = 0; i < 150; i++) {
    for (final x in [_number(-30, 9), _number(-3, 3)]) {
      _checkClose(exp(x), _exp(_exact(x)), 'exp($x)');
    }
    for (final x in [_number(-1022, 1023).abs(), 1 + _number(-20, -1)]) {
      _checkClose(log(x), _log(_exact(x)), 'log($x)');
    }
    for (final x in [_number(-28, 16), _number(-2, 3), _number(14, 1023)]) {
      final (s, c) = _turn(_exact(x));
      _checkClose(sin(x), s, 'sin($x)', percent: 56);
      _checkClose(cos(x), c, 'cos($x)', percent: 56);
      _checkClose(tan(x), _over(s, c), 'tan($x)');
    }
    for (final x in [_number(-28, 0), _number(-2, 0)]) {
      final sine = _exact(x), other = _root(_one - _times(sine, sine));
      _checkClose(asin(x), _angle(sine, other), 'asin($x)');
      _checkClose(acos(x), _angle(other, sine), 'acos($x)');
      _checkClose(atan(x), _angle(sine, _one), 'atan($x)');
      final y = x * _number(-4, 5);
      _checkClose(atan2(y, x), _angle(_exact(y), sine), 'atan2($y, $x)');
      final exponent = _number(-3, 9), base = _number(-2, 2).abs();
      final log = _times(_log(_exact(base)), _exact(exponent));
      _checkClose(
        pow(base, exponent).toDouble(),
        _exp(log),
        'pow($base, $exponent)',
      );
    }
  }
}

/// The special cases that the comments in dart:math name.
void _checkSpecial() {
  const inf = double.infinity, nan = double.nan;
  void same(num result, double expected) =>
      expect(_bitsOf(result.toDouble()), _bitsOf(expected));
  for (final function in [sin, cos, tan, asin, acos, atan, exp, log]) {
    expect(function(nan).isNaN, isTrue);
  }
  for (final x in [inf, -inf]) {
    expect(sin(x).isNaN && cos(x).isNaN && tan(x).isNaN, isTrue);
    expect(asin(x).isNaN && acos(x).isNaN, isTrue);
  }
  for (final function in [sin, tan, asin, atan]) {
    same(function(-0.0), -0.0);
    same(function(double.minPositive), double.minPositive);
  }
  same(cos(0), 1);
  // Flutter compares turns by one radian exactly.
  same(cos(1), 0.5403023058681398);
  same(acos(1), 0);
  same(acos(-1), pi);
  same(asin(-1), -pi / 2);
  same(atan(-inf), -pi / 2);

  same(exp(inf), inf);
  same(exp(-inf), 0);
  same(exp(710), inf);
  same(exp(-746), 0);
  same(exp(-745.13), double.minPositive);
  same(log(0), -inf);
  same(log(-0.0), -inf);
  same(log(1), 0);
  same(log(inf), inf);
  expect(log(-1).isNaN, isTrue);

  same(atan2(0, -1), pi);
  same(atan2(-0.0, -1), -pi);
  same(atan2(-0.0, 1), -0.0);
  same(atan2(-1, 0), -pi / 2);
  same(atan2(inf, -inf), 3 * pi / 4);
  same(atan2(1, -inf), pi);
  same(atan2(-inf, 1), -pi / 2);
  same(atan2(double.minPositive, double.minPositive), pi / 4);
  same(atan2(1e-300, 1e300), 0);
  expect(atan2(nan, inf).isNaN && atan2(0, nan).isNaN, isTrue);

  same(pow(nan, 0), 1);
  same(pow(1.0, nan), 1);
  expect(pow(nan, 1.0).isNaN && pow(2.0, nan).isNaN, isTrue);
  same(pow(0.0, -3), inf);
  same(pow(-0.0, -3), -inf);
  same(pow(-0.0, 3), -0.0);
  same(pow(-0.0, 2.5), 0);
  for (final x in [0.1, -1.7, -0.0, 1e-200, -inf, 1e200, double.minPositive]) {
    same(pow(x, 2), x * x);
    same(pow(x, 2.0), x * x);
  }
  expect(pow(nan, 2).isNaN, isTrue);
  same(pow(-inf, 3), -inf);
  same(pow(-inf, -3), -0.0);
  same(pow(-1.0, inf), 1);
  same(pow(0.5, -inf), inf);
  same(pow(2.0, -inf), 0);
  same(pow(-2.0, 3), -8);
  expect(pow(-2.0, 0.5).isNaN, isTrue);
  same(pow(-1.0, 1e300), 1);
  same(pow(2.0, 1024), inf);
  same(pow(-2.0, 1025), -inf);
  same(pow(2.0, -1074), double.minPositive);
  same(pow(double.minPositive, 1.0), double.minPositive);
  same(pow(1.0000000000000002, 1e300), inf);
}

void main() {
  test('errors below one unit in the last place', _checkErrors);
  test('special cases', _checkSpecial);
}
