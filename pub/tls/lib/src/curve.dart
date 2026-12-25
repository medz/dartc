/// The curves P-256 and P-384 of
/// [SP 800-186](https://csrc.nist.gov/pubs/sp/800/186/final), for the key
/// exchange and the signatures of TLS.
library;

import 'dart:typed_data';

import 'modulus.dart';

/// The points of y² = x³ − 3x + b.
///
/// A point is given in the uncompressed form of TLS: a four, and the two
/// coordinates from their highest bytes. A number has [bytes] bytes.
final class Curve._(
  final _Prime _field,
  final Modulus _order,
  final Uint8List _bBytes,
  final Uint8List _x,
  final Uint8List _y,
) {
  /// What gives the inverse of a number as its exponent.
  late final Uint8List _inverting = _lessTwo(_field.bytes),
      _invertingInOrder = _lessTwo(_order.bytes);
  late final Int64List _b = _field.enter(_bBytes);

  /// The multiples of the generator.
  late final List<_Point> _generator = _multiples(
    _Point(_field.enter(_x), _field.enter(_y), Int64List.fromList(_field.one)),
  );

  /// Numbers for the steps of a sum.
  late final List<Int64List> _steps = [
    for (var i = 0; i < 8; i++) Int64List(_field.size),
  ];

  static final p256 = Curve._(
    _Prime256(),
    Modulus(
      _bytes(
        'ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551',
      ),
    ),
    _bytes('5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b'),
    _bytes('6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296'),
    _bytes('4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5'),
  );

  static final p384 = Curve._(
    _Prime384(),
    Modulus(
      _bytes(
        'ffffffffffffffffffffffffffffffffffffffffffffffff'
        'c7634d81f4372ddf581a0db248b0a77aecec196accc52973',
      ),
    ),
    _bytes(
      'b3312fa7e23ee7e4988e056be3f82d19181d9c6efe814112'
      '0314088f5013875ac656398d8a2ed19d2a85c8edd3ec2aef',
    ),
    _bytes(
      'aa87ca22be8b05378eb1c71ef320ad746e1d3b628ba79b98'
      '59f741e082542a385502f25dbf55296c3a545e3872760ab7',
    ),
    _bytes(
      '3617de4a96262c6f5d9e98bf9292dc29f8f41dbd289a147c'
      'e9da3113b5f0b8c00a60b1ce1d7e819d7a431d7c90ea0e5f',
    ),
  );

  /// The length of a coordinate and of a private key.
  int get bytes => _field.bytes.length;

  /// The public key of the private [key] of random bytes, or null if [key] is
  /// none, which almost never happens at the right length. Whether it is one is no secret.
  Uint8List? publicKey(Uint8List key) {
    if (!_isKey(key)) return null;
    final (x, y) = _multiple(key, _generator);
    return Uint8List(1 + 2 * bytes)
      ..[0] = 4
      ..setAll(1, x)
      ..setAll(1 + bytes, y);
  }

  /// The secret that the private [key], which has a public key, shares with the
  /// public key [peer], or null if [peer] is no point of the curve.
  Uint8List? secret(Uint8List key, Uint8List peer) {
    if (key.length != bytes) throw ArgumentError('A key has $bytes bytes.');
    final point = _point(peer);
    if (point == null) return null;
    final (x, y) = _multiple(key, _multiples(point));
    // It tells x, but for three choices.
    y.fillRange(0, bytes, 0);
    return x;
  }

  /// Whether the numbers [r] and [s] are a signature by the private key of the
  /// public key [signer], for data with the digest [digest].
  bool verify(Uint8List signer, Uint8List digest, Uint8List r, Uint8List s) {
    final point = _point(signer);
    if (point == null || !_isKey(r) || !_isKey(s)) return false;
    final n = _order, length = bytes;
    final inverse = n.power(n.enter(s), _invertingInOrder);
    Uint8List times(Uint8List number) {
      final product = n.enter(number);
      n.multiply(product, product, inverse);
      return n.leave(product, length);
    }

    final used = digest.length > length
        ? Uint8List.sublistView(digest, 0, length)
        : digest;
    final sum = _sumOfMultiples(
      times(Uint8List.fromList(used)),
      times(r),
      _multiples(point),
    );
    if (sum == null) return false;
    final x = n.leave(n.enter(_coordinates(sum).$1), length);
    return _areEqual(x, r);
  }

  /// Whether [key] is above zero and below the order. Only the answer is told.
  bool _isKey(Uint8List key) {
    if (key.length != bytes) return false;
    var bits = 0, borrow = 0;
    for (var i = bytes - 1; i >= 0; i--) {
      bits |= key[i];
      borrow = key[i] - _order.bytes[i] + borrow >> 8;
    }
    return borrow & -bits >> 8 != 0;
  }

  /// The point that [bytes] give, or null if they give none.
  _Point? _point(Uint8List bytes) {
    final length = this.bytes, p = _field;
    if (bytes.length != 1 + 2 * length || bytes[0] != 4) return null;
    final xBytes = bytes.sublist(1, 1 + length);
    final yBytes = bytes.sublist(1 + length);
    if (!_isBelow(xBytes, p.bytes) || !_isBelow(yBytes, p.bytes)) return null;
    final x = p.enter(xBytes), y = p.enter(yBytes);
    // y² against (x² − 3) x + b.
    final [left, right, ...] = _steps;
    p.multiply(left, y, y);
    p.multiply(right, x, x);
    for (var i = 0; i < p.size; i++) {
      right[i] -= 3 * p.one[i];
    }
    p.settle(right);
    p.multiply(right, right, x);
    for (var i = 0; i < p.size; i++) {
      left[i] -= right[i] + _b[i];
    }
    p.settle(left);
    if (!_isZero(left)) return null;
    return _Point(x, y, Int64List.fromList(p.one));
  }

  /// The coordinates of [point]. Those of the point at infinity are zero.
  (Uint8List, Uint8List) _coordinates(_Point point) {
    final p = _field;
    final inverse = p.power(point.z, _inverting), power = Int64List(p.size);
    p.multiply(power, inverse, inverse);
    p.multiply(point.x, point.x, power);
    p.multiply(power, power, inverse);
    p.multiply(point.y, point.y, power);
    inverse.fillRange(0, p.size, 0);
    power.fillRange(0, p.size, 0);
    return (p.leave(point.x, bytes), p.leave(point.y, bytes));
  }

  /// [point] times each number from 1 to 15, at one less.
  List<_Point> _multiples(_Point point) {
    final multiples = [point];
    for (var i = 2; i < 16; i++) {
      final next = _Point.zero(_field.size);
      i.isEven
          ? _double(next, multiples[i ~/ 2 - 1])
          : _add(next, multiples[i - 2], point);
      multiples.add(next);
    }
    return multiples;
  }

  /// The coordinates of [key] times the point that [multiples] are of, for a
  /// secret key above zero and below the order.
  ///
  /// Four bits of the key at a time add a multiple. The sum is right except
  /// where a mask replaces it: the point so far is at infinity, or the multiple
  /// is. The point so far is no other multiple of the same four bits, since
  /// then the key would reach the order.
  (Uint8List, Uint8List) _multiple(Uint8List key, List<_Point> multiples) {
    final size = _field.size;
    final point = _Point.zero(size), sum = _Point.zero(size);
    final chosen = _Point.zero(size);
    // All ones once a bit of the key was one.
    var started = 0;
    for (var i = 0; i < 2 * key.length; i++) {
      for (var j = 0; j < 4; j++) {
        _double(point, point);
      }
      final digit = key[i >> 1] >> 4 * (~i & 1) & 15;
      chosen.clear();
      for (var j = 0; j < 15; j++) {
        chosen.mix(-1, multiples[j], (digit ^ j + 1) - 1 >> 63);
      }
      _add(sum, point, chosen);
      final adds = -digit >> 63;
      point.mix(started & ~adds, sum, started & adds);
      point.mix(-1, chosen, ~started);
      started |= adds;
    }
    final result = _coordinates(point);
    for (final used in [point, sum, chosen]) {
      used.clear();
    }
    for (final step in _steps) {
      step.fillRange(0, size, 0);
    }
    _field.clear();
    return result;
  }

  /// [first] times the generator and [second] times the point that [multiples]
  /// are of, or null for the point at infinity. The time tells the numbers.
  _Point? _sumOfMultiples(
    Uint8List first,
    Uint8List second,
    List<_Point> multiples,
  ) {
    _Point? sum;
    var next = _Point.zero(_field.size);
    void add(_Point multiple) {
      final before = sum;
      if (before == null) {
        sum = _Point.zero(_field.size)..mix(0, multiple, -1);
        return;
      }
      _add(next, before, multiple);
      sum = next;
      next = before;
      // Zero is a product of zero limbs or the prime, as [_Prime] has it.
      if (sum!.z[0] + 1 & 0x3ffffff > 1 || !_isZero(sum!.z)) return;
      // The two had the same x: they are the same point, or give infinity.
      final isSame = _isZero(_steps[_slope]);
      if (isSame) _double(sum!, before);
      if (!isSame) sum = null;
    }

    for (var i = 0; i < 2 * first.length; i++) {
      if (sum case final sum?) {
        for (var j = 0; j < 4; j++) {
          _double(sum, sum);
        }
      }
      final shift = 4 * (~i & 1);
      final a = first[i >> 1] >> shift & 15, b = second[i >> 1] >> shift & 15;
      if (a > 0) add(_generator[a - 1]);
      if (b > 0) add(multiples[b - 1]);
    }
    return sum;
  }

  /// Which of [_steps] holds the difference of the y of two points in [_add].
  static const _slope = 3;

  /// Writes the sum of [a] and [b] to [out], which is neither. The z is zero if
  /// both have the same x.
  void _add(_Point out, _Point a, _Point b) {
    final p = _field, size = p.size;
    final [zz, x, across, slope, square, cube, y, _] = _steps;
    // Both points at the common z.
    p.multiply(zz, b.z, b.z);
    p.multiply(x, a.x, zz);
    p.multiply(zz, zz, b.z);
    p.multiply(y, a.y, zz);
    p.multiply(zz, a.z, a.z);
    p.multiply(across, b.x, zz);
    p.multiply(zz, zz, a.z);
    p.multiply(slope, b.y, zz);
    for (var i = 0; i < size; i++) {
      across[i] -= x[i];
      slope[i] -= y[i];
    }
    p.multiply(zz, a.z, b.z);
    p.multiply(out.z, zz, across);
    p.multiply(square, across, across);
    p.multiply(cube, square, across);
    p.multiply(x, x, square);
    p.multiply(y, y, cube);
    final outX = out.x, outY = out.y;
    p.multiply(outX, slope, slope);
    for (var i = 0; i < size; i++) {
      outX[i] -= cube[i] + 2 * x[i];
    }
    p.settle(outX);
    for (var i = 0; i < size; i++) {
      x[i] -= outX[i];
    }
    p.multiply(outY, slope, x);
    for (var i = 0; i < size; i++) {
      outY[i] -= y[i];
    }
    p.settle(outY);
  }

  /// Writes [a] twice to [out], which may be [a].
  void _double(_Point out, _Point a) {
    final p = _field, size = p.size;
    final [zz, yy, xyy, slope, minus, plus, _, _] = _steps;
    final x = a.x, y = a.y;
    p.multiply(zz, a.z, a.z);
    p.multiply(yy, y, y);
    p.multiply(xyy, x, yy);
    for (var i = 0; i < size; i++) {
      minus[i] = x[i] - zz[i];
      plus[i] = 3 * (x[i] + zz[i]);
    }
    p.multiply(slope, minus, plus);
    for (var i = 0; i < size; i++) {
      plus[i] = 2 * y[i];
    }
    p.multiply(out.z, plus, a.z);
    final outX = out.x, outY = out.y;
    p.multiply(outX, slope, slope);
    for (var i = 0; i < size; i++) {
      outX[i] -= 8 * xyy[i];
    }
    p.settle(outX);
    for (var i = 0; i < size; i++) {
      xyy[i] = 4 * xyy[i] - outX[i];
    }
    p.multiply(outY, slope, xyy);
    p.multiply(yy, yy, yy);
    for (var i = 0; i < size; i++) {
      outY[i] -= 8 * yy[i];
    }
    p.settle(outY);
  }

  /// Whether [a] is zero. The time tells it.
  bool _isZero(Int64List a) => _field.leave(a, bytes).every((b) => b == 0);
}

/// The point with the coordinates x / z² and y / z³.
final class _Point(final Int64List x, final Int64List y, final Int64List z) {
  new zero(int size) : this(Int64List(size), Int64List(size), Int64List(size));

  /// Keeps the bits of [keep], and adds those of [other] in [take].
  void mix(int keep, _Point other, int take) {
    _mix(x, keep, other.x, take);
    _mix(y, keep, other.y, take);
    _mix(z, keep, other.z, take);
  }

  static void _mix(Int64List a, int keep, Int64List b, int take) {
    for (var i = 0; i < a.length; i++) {
      a[i] = a[i] & keep | b[i] & take;
    }
  }

  void clear() {
    x.fillRange(0, x.length, 0);
    y.fillRange(0, y.length, 0);
    z.fillRange(0, z.length, 0);
  }
}

/// The remainders modulo the prime of a curve. Its lowest limb is 2^26 − 1, so
/// the lowest limb of a product is itself how often the prime has to be added.
abstract base class _Prime(super.bytes) extends Modulus {
  /// The bits of the prime in the last limb.
  late final int _topBits = 8 * bytes.length - 26 * (size - 1);

  /// Brings the sum [a] of a few remainders, whose limbs were just added, to
  /// one that is hardly below zero or above the prime.
  void settle(Int64List a) {
    final last = size - 1;
    final times = a[last] + (a[last - 1] >> 26) >> _topBits;
    subtract(a, times);
  }
}

final class _Prime256() extends _Prime {
  this
    : super(
        _bytes(
          'ffffffff00000001000000000000000000000000ffffffffffffffffffffffff',
        ),
      );

  // 2^256 − 2^224 + 2^192 + 2^96 − 1.
  @override
  void reduce(Int64List product) {
    for (var i = 0; i < 10; i++) {
      final limb = product[i], times = limb & 0x3ffffff;
      product[i + 1] += limb >> 26;
      product[i + 3] += times << 18;
      product[i + 7] += times << 10;
      product[i + 8] -= times << 16;
      product[i + 9] += times << 22;
    }
  }
}

final class _Prime384() extends _Prime {
  this
    : super(
        _bytes(
          'ffffffffffffffffffffffffffffffffffffffffffffffff'
          'fffffffffffffffeffffffff0000000000000000ffffffff',
        ),
      );

  // 2^384 − 2^128 − 2^96 + 2^32 − 1.
  @override
  void reduce(Int64List product) {
    for (var i = 0; i < 15; i++) {
      final limb = product[i], times = limb & 0x3ffffff;
      product[i + 1] += (limb >> 26) + (times << 6);
      product[i + 3] -= times << 18;
      product[i + 4] -= times << 24;
      product[i + 14] += times << 20;
    }
  }
}

/// The bytes of the hexadecimal [digits].
Uint8List _bytes(String digits) {
  final bytes = Uint8List(digits.length ~/ 2);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = int.parse(digits.substring(2 * i, 2 * i + 2), radix: 16);
  }
  return bytes;
}

/// [number] less two, which its last byte holds.
Uint8List _lessTwo(Uint8List number) =>
    Uint8List.fromList(number)..[number.length - 1] -= 2;

/// Whether [a] is below [b] of the same length. The time tells them.
bool _isBelow(Uint8List a, Uint8List b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return a[i] < b[i];
  }
  return false;
}

/// Whether [a] and [b] of the same length are equal. The time tells it.
bool _areEqual(Uint8List a, Uint8List b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
