import 'dart:core' hide BigInt;
import 'dart:core' as vm;
import 'dart:math';

import 'package:dartc_libraries/core/core.dart';
import 'package:test/test.dart';

final _random = Random(1);

/// Integers of up to [bits] bits, many with long runs of equal bits, where
/// carries and estimated quotient digits go wrong.
(BigInt, vm.BigInt) _pick(int bits) {
  var value = vm.BigInt.zero;
  for (var left = _random.nextInt(bits + 1); left > 0;) {
    final count = 1 + _random.nextInt(min(left, 96));
    final chunk = switch (_random.nextInt(3)) {
      0 => vm.BigInt.zero,
      1 => (vm.BigInt.one << count) - vm.BigInt.one,
      _ => vm.BigInt.from(_random.nextInt(1 << 32)).toUnsigned(count),
    };
    value = value << count | chunk;
    left -= count;
  }
  if (_random.nextBool()) value = -value;
  return (BigInt.parse('$value'), value);
}

void _same(BigInt ours, vm.BigInt theirs, String what) {
  assert('$ours' == '$theirs', '$what: $ours is not $theirs');
  assert(ours.sign == theirs.sign && ours.bitLength == theirs.bitLength, what);
}

void _checkArithmetic(int bits) {
  final (a, x) = _pick(bits);
  final (b, y) = _pick(bits);
  _same(a + b, x + y, '$x + $y');
  _same(a - b, x - y, '$x - $y');
  _same(a * b, x * y, '$x * $y');
  _same(a * a, x * x, '$x squared');
  _same(-a, -x, '-$x');
  _same(a.abs(), x.abs(), '|$x|');
  _same(a & b, x & y, '$x & $y');
  _same(a | b, x | y, '$x | $y');
  _same(a ^ b, x ^ y, '$x ^ $y');
  _same(~a, ~x, '~$x');
  final shift = _random.nextInt(130);
  _same(a << shift, x << shift, '$x << $shift');
  _same(a >> shift, x >> shift, '$x >> $shift');
  _same(a.toUnsigned(shift), x.toUnsigned(shift), '$x unsigned $shift');
  _same(a.toSigned(shift + 1), x.toSigned(shift + 1), '$x signed $shift');
  _same(a.gcd(b), x.gcd(y), 'gcd($x, $y)');
  assert(a.compareTo(b).sign == x.compareTo(y).sign);
  assert((a == b) == (x == y) && (a < b) == (x < y) && (a >= b) == (x >= y));
  assert(a == a + b - b && a.hashCode == (a + b - b).hashCode);
  assert(identical(a.toDouble(), x.toDouble()), '$x.toDouble()');
  assert(a.toInt() == x.toInt() && a.isValidInt == x.isValidInt, '$x');
  assert(a.isEven == x.isEven && a.isOdd == x.isOdd);
  final radix = 2 + _random.nextInt(35);
  final text = a.toRadixString(radix);
  assert(text == x.toRadixString(radix), '$x in base $radix');
  assert(BigInt.parse(text, radix: radix) == a);
  if (b.sign == 0) return;
  _same(a ~/ b, x ~/ y, '$x ~/ $y');
  _same(a.remainder(b), x.remainder(y), '$x remainder $y');
  _same(a % b, x % y, '$x % $y');
}

void _checkPowers() {
  for (var i = 0; i < 300; i++) {
    final (a, x) = _pick(100);
    final (b, y) = _pick(80);
    final (m, z) = _pick(100);
    final exponent = _random.nextInt(12);
    _same(a.pow(exponent), x.pow(exponent), '$x ^ $exponent');
    if (m.sign == 0) continue;
    final modulus = m.abs(), w = z.abs();
    _same(a.modPow(b.abs(), modulus), x.modPow(y.abs(), w), '$x ^ $y % $w');
  }
}

void _checkInverse(vm.BigInt x, vm.BigInt modulus) {
  final a = BigInt.parse('$x'), m = BigInt.parse('$modulus');
  if (x.gcd(modulus) == vm.BigInt.one) {
    final inverse = a.modInverse(m);
    _same(inverse, x.modInverse(modulus), '$x inverse $modulus');
    assert(inverse * a % m == BigInt.one % m);
  } else {
    expect(() => a.modInverse(m), throwsArgumentError, reason: '$x, $modulus');
  }
}

void _checkInverses() {
  final one = vm.BigInt.one;
  for (final bits in [20, 63, 64, 65, 127, 200, 700, 3000]) {
    for (var i = 0; i < 60; i++) {
      final x = _pick(bits).$2, modulus = _pick(bits).$2.abs() + one;
      _checkInverse(x, modulus);
      // Numbers that differ little, and by much.
      _checkInverse(modulus - one, modulus);
      _checkInverse(modulus + one, modulus);
      _checkInverse(vm.BigInt.from(3), modulus);
      _checkInverse(x, one << bits);
    }
  }
  // All quotients are one here, so the steps are as many as there can be.
  var (a, b) = (one, one);
  for (var i = 0; i < 1500; i++) {
    (a, b) = (b, a + b);
    if (i < 200 || i % 50 == 0) _checkInverse(a, b);
  }
}

void _checkEdges() {
  const least = -0x8000000000000000;
  assert(BigInt.from(1e30).toString() == '1000000000000000019884624838656');
  assert(BigInt.from(-10.99).toInt() == -10 && BigInt.from(0.99).sign == 0);
  assert(BigInt.from(least).toInt() == least);
  assert(BigInt.one << 1024 > BigInt.from(double.maxFinite));
  assert((BigInt.one << 1024).toDouble() == double.infinity);
  assert(BigInt.parse('+0xFF').toInt() == 255);
  assert(BigInt.zero / BigInt.two == 0);
  for (final text in ['', '-', '0x', ' 1', '1.0', 'z']) {
    assert(BigInt.tryParse(text) == null, text);
    expect(() => BigInt.parse(text), throwsA(isA<FormatException>()));
  }
  expect(() => BigInt.one ~/ BigInt.zero, throwsA(isA<UnsupportedError>()));
  expect(() => BigInt.from(double.nan), throwsA(isA<UnsupportedError>()));
  expect(
    () => BigInt.two.modInverse(BigInt.from(4)),
    throwsA(isA<ArgumentError>()),
  );
  expect(() => BigInt.one << -1, throwsA(isA<ArgumentError>()));
  expect(() => BigInt.one.toRadixString(1), throwsA(isA<ArgumentError>()));
}

void main() {
  test('inverses', _checkInverses);
  for (final bits in [31, 32, 64, 65, 130, 700, 4096]) {
    test('operations on up to $bits bits', () {
      for (var i = 0; i < (bits > 1000 ? 100 : 1500); i++) {
        _checkArithmetic(bits);
      }
    });
  }
  test('powers and inverses', _checkPowers);
  test('conversions, invalid text and invalid operands', _checkEdges);
}
