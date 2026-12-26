/// The curves P-256 and P-384 of
/// [SP 800-186](https://csrc.nist.gov/pubs/sp/800/186/final), for the key
/// exchange and the signatures of TLS.
library;

import 'dart:math' show min;
import 'dart:typed_data';

import 'hash.dart';
import 'hmac.dart';
import 'prime_field.dart';
import 'wipe.dart';

/// The points of y² = x³ − 3x + b.
///
/// A point is given in the uncompressed form of TLS: a four, and the two
/// coordinates from their highest bytes. A number has [bytes] bytes.
final class Curve._(
  final PrimeField _field,
  final Uint8List _order,
  final Uint8List _bBytes,
  final Uint8List _x,
  final Uint8List _y,
) {
  late final Int64List _b = _field.enter(_bBytes);

  /// The numbers modulo the order.
  late final _scalars = AnyModulus(_order);

  /// The multiples of the generator.
  late final List<_Point> _generator = _multiples(
    _Point(_field.enter(_x), _field.enter(_y), Int64List.fromList(_field.one)),
  );

  /// Numbers for the steps of a sum.
  late final List<Int64List> _steps = [
    for (var i = 0; i < 8; i++) Int64List(_field.size),
  ];

  static final p256 = Curve._(
    Prime256(
      _bytes(
        'ffffffff00000001000000000000000000000000ffffffffffffffffffffffff',
      ),
    ),
    _bytes('ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551'),
    _bytes('5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b'),
    _bytes('6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296'),
    _bytes('4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5'),
  );

  static final p384 = Curve._(
    Prime384(
      _bytes(
        'ffffffffffffffffffffffffffffffffffffffffffffffff'
        'fffffffffffffffeffffffff0000000000000000ffffffff',
      ),
    ),
    _bytes(
      'ffffffffffffffffffffffffffffffffffffffffffffffff'
      'c7634d81f4372ddf581a0db248b0a77aecec196accc52973',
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
  int get bytes => _field.bytes;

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
    final n = _scalars, length = bytes, inverse = n.invert(n.enter(s));
    Uint8List times(Uint8List number) {
      final product = n.enter(number);
      n.multiply(product, product, inverse);
      return n.leave(product);
    }

    final used = digest.length > length
        ? Uint8List.sublistView(digest, 0, length)
        : digest;
    final sum = _sumOfMultiples(times(used), times(r), _multiples(point));
    if (sum == null) return false;
    // The remainder of its first coordinate is [r]. The field has a few numbers
    // more than there are scalars.
    if (_hasFirst(sum, r)) return true;
    final more = Uint8List(length);
    var carry = 0;
    for (var i = length - 1; i >= 0; i--) {
      carry += r[i] + _order[i];
      more[i] = carry;
      carry >>= 8;
    }
    return carry == 0 && _hasFirst(sum, more);
  }

  /// The numbers of the signature by the private [key], which has a public key,
  /// for data with the [digest] that [hash] gives. [RFC 6979][nonce] makes the
  /// secret number that a signature needs of the key, the digest and [extra],
  /// which should be random: then no error twice in the same signature tells the
  /// key, and no bad source of random bytes does either.
  ///
  /// [nonce]: https://www.rfc-editor.org/rfc/rfc6979#section-3.6
  (Uint8List, Uint8List) sign(
    Uint8List key,
    Hash Function() hash,
    Uint8List digest,
    Uint8List extra,
  ) {
    final n = _scalars, length = bytes;
    final used = Uint8List(length);
    digest.length < length
        ? used.setAll(length - digest.length, digest)
        : used.setRange(0, length, digest);
    final data = n.enter(used), least = n.leave(data);
    // The state of the generator.
    var code = Uint8List(digest.length)..fillRange(0, digest.length, 1);
    var hmac = Hmac(hash, Uint8List(digest.length));
    void mix(List<Uint8List> parts) {
      final next = hmac.of([code, ...parts]);
      hmac.clear();
      hmac = Hmac(hash, next);
      next.fillRange(0, next.length, 0);
      code = hmac.of([code]);
    }

    mix([Uint8List(1), key, least, extra]);
    mix([Uint8List(1)..[0] = 1, key, least, extra]);
    final once = Uint8List(length);
    while (true) {
      for (var at = 0; at < length; at += code.length) {
        final next = hmac.of([code]);
        // It may be a part of the number.
        code.fillRange(0, code.length, 0);
        code = next;
        once.setRange(at, min(length, at + code.length), code);
      }
      if (_isKey(once)) break;
      mix([Uint8List(1)]);
    }
    hmac.clear();
    final (x, y) = _multiple(once, _generator);
    y.fillRange(0, length, 0);
    // Both are zero as seldom as somebody guesses the key.
    final first = n.enter(x), secret = n.enter(key), number = n.enter(once);
    final inverse = n.invert(number), second = Int64List(n.size);
    n.multiply(second, first, secret);
    for (var i = 0; i < n.size; i++) {
      second[i] += data[i];
    }
    n.subtract(second, 0);
    n.multiply(second, second, inverse);
    final signature = (n.leave(first), n.leave(second));
    once.fillRange(0, length, 0);
    code.fillRange(0, code.length, 0);
    for (final used in [secret, number, inverse, second]) {
      wipe(used);
    }
    n.clear();
    return signature;
  }

  /// Whether [key] is above zero and below the order. Only the answer is told.
  bool _isKey(Uint8List key) {
    if (key.length != bytes) return false;
    var bits = 0, borrow = 0;
    for (var i = bytes - 1; i >= 0; i--) {
      bits |= key[i];
      borrow = key[i] - _order[i] + borrow >> 8;
    }
    return borrow & -bits >> 8 != 0;
  }

  /// The point that [bytes] give, or null if they give none.
  _Point? _point(Uint8List bytes) {
    final length = this.bytes, p = _field;
    if (bytes.length != 1 + 2 * length || bytes[0] != 4) return null;
    final xBytes = bytes.sublist(1, 1 + length);
    final yBytes = bytes.sublist(1 + length);
    if (!p.isBelow(xBytes) || !p.isBelow(yBytes)) return null;
    final x = p.enter(xBytes), y = p.enter(yBytes);
    // y² against (x² − 3) x + b.
    final [left, right, ...] = _steps;
    p.multiply(left, y, y);
    p.multiply(right, x, x);
    p.without(right, right, p.one);
    p.add(right, right, p.one, -2);
    p.multiply(right, right, x);
    p.add(right, right, _b, 1);
    p.settle(left, left, right, -1);
    if (!_isZero(left)) return null;
    return _Point(x, y, Int64List.fromList(p.one));
  }

  /// Whether [number] is the first coordinate of [point]. The time tells it.
  bool _hasFirst(_Point point, Uint8List number) {
    final p = _field;
    if (!p.isBelow(number)) return false;
    final x = p.enter(number), zz = Int64List(p.size);
    p.multiply(zz, point.z, point.z);
    p.multiply(x, x, zz);
    p.without(x, x, point.x);
    return _isZero(x);
  }

  /// The coordinates of [point]. Those of the point at infinity are zero.
  (Uint8List, Uint8List) _coordinates(_Point point) {
    final p = _field;
    final inverse = p.invert(point.z), power = Int64List(p.size);
    p.multiply(power, inverse, inverse);
    p.multiply(point.x, point.x, power);
    p.multiply(power, power, inverse);
    p.multiply(point.y, point.y, power);
    wipe(inverse);
    wipe(power);
    return (p.leave(point.x), p.leave(point.y));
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
      for (var j = 0; j < 15; j++) {
        chosen.mix(j == 0 ? 0 : -1, multiples[j], (digit ^ j + 1) - 1 >> 63);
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
      wipe(step);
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
      if (!_field.isZero(sum!.z)) return;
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
    final p = _field;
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
    p.without(across, across, x);
    p.without(slope, slope, y);
    p.multiply(zz, a.z, b.z);
    p.multiply(out.z, zz, across);
    p.multiply(square, across, across);
    p.multiply(cube, square, across);
    p.multiply(x, x, square);
    p.multiply(y, y, cube);
    final outX = out.x, outY = out.y;
    p.multiply(outX, slope, slope);
    p.add(cube, cube, x, 2);
    p.settle(outX, outX, cube, -1);
    p.without(x, x, outX);
    p.multiply(outY, slope, x);
    p.settle(outY, outY, y, -1);
  }

  /// Writes [a] twice to [out], which may be [a].
  void _double(_Point out, _Point a) {
    final p = _field;
    final [zz, yy, xyy, slope, minus, plus, _, _] = _steps;
    final x = a.x, y = a.y;
    p.multiply(zz, a.z, a.z);
    p.multiply(yy, y, y);
    p.multiply(xyy, x, yy);
    p.without(minus, x, zz);
    p.add(plus, x, zz, 1);
    p.add(plus, plus, plus, 2);
    p.multiply(slope, minus, plus);
    p.add(plus, y, y, 1);
    p.multiply(out.z, plus, a.z);
    final outX = out.x, outY = out.y;
    p.multiply(outX, slope, slope);
    p.settle(outX, outX, xyy, -8);
    p.add(xyy, xyy, xyy, 3);
    p.without(xyy, xyy, outX);
    p.multiply(outY, slope, xyy);
    p.multiply(yy, yy, yy);
    p.settle(outY, outY, yy, -8);
  }

  /// Whether the sum [a] of a few remainders is zero. Changes it, but not what it
  /// is a remainder of. The time tells it.
  bool _isZero(Int64List a) {
    _field.multiply(a, a, _field.one);
    return _field.isZero(a);
  }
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
    // The longest numbers here have eight limbs.
    for (var i = 0; i < min(a.length, 8); i++) {
      a[i] = a[i] & keep | b[i] & take;
    }
  }

  void clear() {
    wipe(x);
    wipe(y);
    wipe(z);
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
