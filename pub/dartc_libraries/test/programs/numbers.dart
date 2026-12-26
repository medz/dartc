const _largest = 0x7fffffffffffffff;
const _smallest = -0x8000000000000000;

void main() {
  _texts();
  _bits();
  _division();
  _modular();
  _rounding();
  _order();
  _hashes();
  _booleans();
  _anyValues();
  _integers();
  _staticTypes(int.parse('27'), int.parse('127'));
}

/// A number is equal to one of the other kind, and to nothing else.
void _anyValues() {
  final values = <Object?>[
    0, 1, _largest, 0.0, -0.0, 1.0, 1.5, double.nan, null, //
    true, '1', (1, 2), [1],
  ];
  for (final (i, value) in values.indexed) {
    for (final (list, places) in <(List<Object?>, List<int>)>[
      (<int>[0], [0, 3, 4]),
      (<int>[1], [1, 5]),
      (<int>[_largest], [2]),
      (<double>[0], [0, 3, 4]),
      (<double>[1], [1, 5]),
      (<double>[1.5], [6]),
      (<double>[double.nan], []),
    ]) {
      final isThere = places.contains(i);
      assert(list.contains(value) == isThere, '$list $value');
      assert(list.remove(value) == isThere, '$list $value');
    }
  }
}

/// Texts of an int on both sides of the 18 digits that are read in one loop.
void _integers() {
  for (final (text, value) in [
    ('0', 0),
    ('007', 7),
    ('123456789012345678', 123456789012345678),
    ('999999999999999999', 999999999999999999),
    ('1000000000000000000', 1000000000000000000),
    ('000000000000000000001', 1),
    ('9223372036854775807', _largest),
    ('-9223372036854775808', _smallest),
    ('-12', -12),
    ('+12', 12),
    (' 12 ', 12),
    ('\t-12\n', -12),
    ('12\u00a0', 12),
    ('\u3000-0X1f\u3000', -31),
    ('0x1f', 31),
    ('-0X1F', -31),
    ('0xffffffffffffffff', -1),
  ]) {
    assert(int.parse(text) == value && int.tryParse(text) == value, text);
  }
  for (final text in [
    '',
    ' ',
    '-',
    '+',
    '0x',
    '0x\u3000',
    '1x',
    '12a',
    'a12',
    '1 2',
    '1.0',
    '1e3',
    '--1',
    '- 1',
    '\u0661',
    '1\u0131',
    '9223372036854775808',
    '-9223372036854775809',
    '0x10000000000000000',
  ]) {
    assert(int.tryParse(text) == null, text);
    assert(_throws<FormatException>(() => int.parse(text)), text);
  }
  assert(int.parse('999999999999999999', radix: 10) == 999999999999999999);
  assert(int.parse('12', radix: 3) == 5 && int.tryParse('9', radix: 9) == null);
}

void _texts() {
  for (final (value, text) in [
    (0, '0'),
    (9, '9'),
    (10, '10'),
    (99, '99'),
    (100, '100'),
    (-1, '-1'),
    (-10, '-10'),
  ]) {
    assert('$value' == text && value.toString() == text);
  }
}

void _bits() {
  // x.bitLength == (-x-1).bitLength, and the length excludes the sign.
  for (final (value, length) in [(0, 0), (1, 1), (2, 2), (3, 2), (-4, 2)]) {
    assert(value.bitLength == length && (-value - 1).bitLength == length);
  }
  assert(_largest.bitLength == 63 && _smallest.bitLength == 63);
  assert(0.trailingZeroBitCount == 64 && 8.trailingZeroBitCount == 3);
  assert((-1).oneBitCount == 64 && 7.oneBitCount == 3);
  assert((-1).toUnsigned(5) == 31 && (-1).toUnsigned(63) == _largest);
  assert(16.toSigned(5) == -16 && 239.toSigned(5) == 15);
  assert(_smallest.toSigned(64) == _smallest);
  assert(3.sign == 1 && 0.sign == 0 && _smallest.sign == -1);
  assert((-3).abs() == 3 && _smallest.abs() == _smallest);
}

void _division() {
  for (final (a, b, common) in [
    (4, 2, 2),
    (10, 12, 2),
    (10, 0, 10),
    (0, 0, 0),
    (-2, -3, 1),
    (_smallest, 48, 16),
    (_largest, _largest, _largest),
  ]) {
    assert(a.gcd(b) == common && b.gcd(a) == common);
  }
  // The remainder has the sign of the dividend, the modulo is never negative.
  assert((-5).remainder(3) == -2 && 5.remainder(-3) == 2);
  assert((-5.5).remainder(2.0) == -1.5 && 5.5.remainder(-2.0) == 1.5);
  assert(-5.5 % 2.0 == 0.5 && 5.5 % -2.0 == 1.5);
  assert(!(-4.0 % 2.0).isNegative && (-4.0).remainder(2.0).isNegative);
  // Exact although the quotient has more bits than a double.
  assert(1e300.remainder(3.0) == _bySubtraction(1e300, 3.0));
  assert(double.maxFinite.remainder(double.minPositive) == 0);
  assert(1e18.remainder(0.7) == _bySubtraction(1e18, 0.7));
  assert(3e-320.remainder(7e-323) == _bySubtraction(3e-320, 7e-323));
  assert(5.0.remainder(double.infinity) == 5.0);
  assert(5.0.remainder(0).isNaN && double.infinity.remainder(5).isNaN);
  assert(7.5 ~/ 2 == 3 && -7.5 ~/ 2 == -3);
  assert(_throws<UnsupportedError>(() => 1.0 ~/ 0));
}

/// Each step is exact, by Sterbenz's lemma or because it scales [b].
double _bySubtraction(double a, double b) {
  var rest = a;
  while (rest >= b) {
    var part = b;
    while (part * 2 <= rest) {
      part *= 2;
    }
    rest -= part;
  }
  return rest;
}

void _modular() {
  assert(3.modPow(4, 5) == 1 && (-2).modPow(3, 5) == 2);
  assert(7.modPow(0, 1) == 0 && 0.modPow(0, 7) == 1);
  // 2^61 - 1 and 2^63 - 25 are prime, so Fermat's little theorem holds.
  for (final prime in [(1 << 61) - 1, _largest - 24]) {
    assert(123456789.modPow(prime - 1, prime) == 1);
    final inverse = 987654321987654321.modInverse(prime);
    assert(987654321987654321.modPow(prime - 2, prime) == inverse);
  }
  assert(3.modInverse(11) == 4 && (-3).modInverse(11) == 7);
  assert(5.modInverse(1) == 0);
  assert(_throws<Object>(() => 4.modInverse(8)));
  assert(_throws<Error>(() => 3.modPow(-1, 5)));
  // Up to this modulus a product of two remainders is an int.
  const last = 1 << 31;
  for (final modulus in [last - 1, last, last + 1]) {
    assert((-1).modPow(2, modulus) == 1);
    assert((modulus - 1).modPow(3, modulus) == modulus - 1);
    assert((modulus - 2).modPow(2, modulus) == 4);
  }
  assert(_throws<Error>(() => 3.modInverse(0)));
}

void _rounding() {
  assert(3.5.round() == 4 && (-3.5).round() == -4 && 2.4.round() == 2);
  // Not the integer below, which adding 0.5 would give.
  assert(0.49999999999999994.round() == 0);
  assert(4503599627370497.0.round() == 4503599627370497);
  assert((-0.4).roundToDouble().isNegative && (-0.4).roundToDouble() == 0);
  assert(double.infinity.roundToDouble() == double.infinity);
  assert(double.nan.roundToDouble().isNaN);
  for (final (value, down, up, whole, near) in [
    (1.5, 1, 2, 1, 2),
    (-1.5, -2, -1, -1, -2),
    (2.5, 2, 3, 2, 3),
    (-0.5, -1, 0, 0, -1),
    (0.49999999999999994, 0, 1, 0, 0),
    (-7.0, -7, -7, -7, -7),
    // The largest number that is not whole.
    (
      4503599627370495.5,
      4503599627370495,
      4503599627370496,
      4503599627370495,
      4503599627370496,
    ),
    (_smallest.toDouble(), _smallest, _smallest, _smallest, _smallest),
    (9223372036854775808.0, _largest, _largest, _largest, _largest),
  ]) {
    assert(value.floor() == down && value.ceil() == up);
    assert(value.truncate() == whole && value.round() == near);
    // The nearest double of the largest int is one more.
    assert(value.floorToDouble() == down.toDouble());
    assert(value.ceilToDouble() == up.toDouble());
    assert(value.truncateToDouble() == whole.toDouble());
    assert(value.roundToDouble() == near.toDouble());
  }
  assert(1e300.truncate() == _largest && (-1e300).floor() == _smallest);
  for (final value in [double.nan, double.infinity]) {
    assert(_throws<UnsupportedError>(() => value.round()));
    assert(_throws<UnsupportedError>(() => value.floor()));
    assert(_throws<UnsupportedError>(() => value.ceil()));
    assert(_throws<UnsupportedError>(() => value.toInt()));
  }
}

void _order() {
  // compareTo is a total order.
  final ascending = <num>[
    double.negativeInfinity,
    -1e300,
    _smallest,
    -0.5,
    -0.0,
    0,
    double.minPositive,
    9007199254740992.0,
    9007199254740993,
    _largest,
    9223372036854775808.0,
    double.infinity,
    double.nan,
  ];
  for (var i = 0; i < ascending.length; i++) {
    for (var j = 0; j < ascending.length; j++) {
      assert(ascending[i].compareTo(ascending[j]).sign == (i - j).sign);
    }
  }
  assert(0.compareTo(0.0) == 0 && 0.compareTo(-0.0) == 1);
  assert(10.5.clamp(5, 10.0) == 10.0 && 0.75.clamp(5, 10.0) is int);
  assert((-0.0).clamp(-5, 5.0).isNegative && double.nan.clamp(0, 1) == 1);
  assert(_throws<ArgumentError>(() => 1.clamp(2, 1)));
  const least = -0x8000000000000000;
  for (final (value, low, high, nearest) in [
    (3, 1, 5, 3),
    (0, 1, 5, 1),
    (9, 1, 5, 5),
    (7, 4, 4, 4),
    (least, -1, ~least, -1),
    (~least, least, 1, 1),
  ]) {
    assert(value.clamp(low, high) == nearest);
  }
  assert((-0.0).sign.isNegative && double.nan.sign.isNaN);
  assert(!double.nan.isNegative && (-0.0).isNegative);
}

void _hashes() {
  // Equal numbers have equal hash codes.
  for (final value in [0, 1, -1, 1 << 52, 1 << 53, 1 << 62, _smallest]) {
    final same = value.toDouble();
    assert(same == value && same.hashCode == value.hashCode);
  }
  assert((-0.0).hashCode == 0.hashCode);
  assert(0.5.hashCode != 0.25.hashCode);
}

void _booleans() {
  assert(bool.parse('true') && !bool.parse('False', caseSensitive: false));
  assert(bool.tryParse('True') == null);
  assert(_throws<FormatException>(() => bool.parse('yes')));
}

bool _throws<T extends Object>(Object? Function() action) {
  try {
    action();
  } on T {
    return true;
  }
  return false;
}

/// `remainder` and `clamp` declare `num`, and the types of their operands can
/// narrow a call to `int` or `double`, as for the arithmetic operators.
void _staticTypes<T extends int>(T x, int y) {
  assert(y ^ (y - x.remainder(7)) == 6);
  assert(y ^ (y - x.clamp(1, 9)) == (127 ^ 118));
  assert(x.remainder(7).bitLength == 3 && x.clamp(1, 9).bitLength == 4);
  assert(x.remainder(x.remainder(5)).isOdd);
  final some = int.tryParse('$x');
  assert(some?.remainder(5).isEven == true);
  assert(some?.clamp(0, y).isOdd == true);

  final half = x / 2;
  final num mixed = x;
  double z = x.remainder(half);
  assert(z == 0 && half.remainder(x) == 13.5);
  z = half.clamp(0.0, 1.0);
  assert(-z == -1);
  assert(x.remainder(mixed) + mixed.remainder(x) == 0);
  assert(x.clamp(0, half) == 13.5 && mixed.clamp(x, x) == 27);
  assert((x + 1).isEven && (x - 1).isEven && (x * 2).isEven);
  assert((x % 4).bitLength == 2 && (x + half).floorToDouble() == 40);
}
