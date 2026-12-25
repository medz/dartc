/// The key exchange X25519 of [RFC 7748](https://www.rfc-editor.org/rfc/rfc7748).
library;

import 'dart:typed_data';

/// The public key of the private [key] of 32 random bytes.
Uint8List x25519PublicKey(Uint8List key) =>
    _multiple(key, Uint8List(32)..[0] = 9);

/// The secret that the private [key] shares with the public key [peer], or null
/// if [peer] has no 32 bytes, or is one of the few that share the same secret
/// with everybody.
Uint8List? x25519Secret(Uint8List key, Uint8List peer) {
  if (peer.length != 32) return null;
  final secret = _multiple(key, peer);
  var bits = 0;
  for (final byte in secret) {
    bits |= byte;
  }
  return bits == 0 ? null : secret;
}

/// A number modulo 2^255 − 19 as five limbs without signs, of 51 bits each. Limb
/// `i` counts 2^(51 i).
///
/// A result of [_multiply], [_square], [_addScaled] or [_read] has no limb above
/// 2^51 + 2^23. A sum of two such numbers stays below 2^52 + 2^24 and a
/// difference below 3 · 2^51 + 2^24, and both may be multiplied as they are.
typedef _Number = Int64List;

const _mask = (1 << 51) - 1;

_Number _number(int value) => Int64List(5)..[0] = value;

/// The first coordinate of [key] times the point with the first coordinate
/// [point].
Uint8List _multiple(Uint8List key, Uint8List point) {
  if (key.length != 32) throw ArgumentError('A key has 32 bytes.');
  final scalar = Uint8List.fromList(key);
  scalar[0] &= 248;
  scalar[31] = scalar[31] & 127 | 64;
  final base = _read(point);
  // Two multiples of the point whose difference is the point, each a fraction.
  final x2 = _number(1), z2 = _number(0), x3 = _read(point), z3 = _number(1);
  final a = _number(0), b = _number(0), c = _number(0), d = _number(0);
  var swapped = 0;
  for (var i = 254; i >= 0; i--) {
    final bit = scalar[i >> 3] >> (i & 7) & 1;
    _swap(x2, x3, swapped ^ bit);
    _swap(z2, z3, swapped ^ bit);
    swapped = bit;
    _addAndSubtract(a, b, x2, z2);
    _addAndSubtract(c, d, x3, z3);
    _multiply(d, d, a);
    _multiply(c, c, b);
    _addAndSubtract(x3, z3, d, c);
    _square(x3, x3, 1);
    _square(z3, z3, 1);
    _multiply(z3, z3, base);
    _square(a, a, 1);
    _square(b, b, 1);
    _multiply(x2, a, b);
    _addAndSubtract(c, b, a, b);
    _addScaled(z2, a, b);
    _multiply(z2, z2, b);
  }
  _swap(x2, x3, swapped);
  _swap(z2, z3, swapped);
  _invert(z2, z2);
  _multiply(x2, x2, z2);
  final result = _write(x2);
  scalar.fillRange(0, 32, 0);
  for (final number in [x2, z2, x3, z3, a, b, c, d]) {
    number.fillRange(0, 5, 0);
  }
  return result;
}

/// The number of the 255 bits at the start of [bytes].
_Number _read(Uint8List bytes) {
  final data = ByteData.sublistView(bytes), out = _number(0);
  for (var i = 0; i < 5; i++) {
    // The last limb is within the last eight bytes.
    final bit = 51 * i, at = i < 4 ? bit >> 3 : 24;
    out[i] = data.getUint64(at, .little) >>> bit - 8 * at & _mask;
  }
  return out;
}

/// The bytes of the least number from zero that equals [a].
Uint8List _write(_Number a) {
  // How many times 2^255 − 19 fits: the part above 2^255 once 19 is added.
  var over = 19;
  for (var i = 0; i < 5; i++) {
    over = a[i] + over >>> 51;
  }
  final bytes = Uint8List(32), data = ByteData.sublistView(bytes);
  var carry = 19 * over, last = 0;
  for (var i = 0; i < 5; i++) {
    carry += a[i];
    final limb = carry & _mask;
    carry >>>= 51;
    if (i > 0) {
      final word = last >>> 13 * (i - 1) | limb << 64 - 13 * i;
      data.setUint64(8 * (i - 1), word, .little);
    }
    last = limb;
  }
  return bytes;
}

/// Exchanges [a] and [b] if [swap] is one, and not if it is zero.
void _swap(_Number a, _Number b, int swap) {
  for (var i = 0; i < 5; i++) {
    final change = -swap & (a[i] ^ b[i]);
    a[i] ^= change;
    b[i] ^= change;
  }
}

void _addAndSubtract(_Number sum, _Number difference, _Number a, _Number b) {
  // Twice 2^255 − 19 keeps each limb of the difference above zero.
  var twice = 0xfffffffffffda;
  for (var i = 0; i < 5; i++) {
    final x = a[i], y = b[i];
    sum[i] = x + y;
    difference[i] = x + twice - y;
    twice = 0xffffffffffffe;
  }
}

/// The upper 64 bits of the product of two words without signs.
@pragma('dartc:machine', 'multiplyHigh')
@pragma('vm:prefer-inline')
int _multiplyHigh(int a, int b) {
  const half = 0xffffffff;
  final x = a & half, y = a >>> 32, u = b & half, v = b >>> 32;
  final middle = y * u + (x * u >>> 32);
  final other = x * v + (middle & half);
  return y * v + (middle >>> 32) + (other >>> 32);
}

/// Adds the product of [a] and [b] to a number that is [high] times 2^51 and
/// [low], where the low part takes 51 bits of the product. [a] has at most 56
/// bits and [b] at most 59, so that with the 13 bits they are moved by, the
/// parts of the product are the halves of 128 bits.
///
/// A limb times another, or a double or 19 times one, adds less than 2^60 to
/// [high], so five of them fit, and need no carry from the low part.
@pragma('vm:prefer-inline')
(int, int) _plusProduct(int low, int high, int a, int b) {
  final x = a << 8, y = b << 5;
  return (low + (x * y >>> 13), high + _multiplyHigh(x, y));
}

/// Adds to [a] the product of [b] and (486662 − 2) / 4, a constant of the curve.
void _addScaled(_Number out, _Number a, _Number b) {
  var carry = 0;
  for (var i = 0; i < 5; i++) {
    final (low, high) = _plusProduct(a[i] + carry, 0, 121665, b[i]);
    out[i] = low & _mask;
    carry = high + (low >>> 51);
  }
  out[0] += 19 * carry;
}

/// Multiplies. What is above 2^255 counts 19 times.
void _multiply(_Number out, _Number a, _Number b) {
  final a0 = a[0], a1 = a[1], a2 = a[2], a3 = a[3], a4 = a[4];
  final b0 = b[0], b1 = b[1], b2 = b[2], b3 = b[3], b4 = b[4];
  final w1 = 19 * b1, w2 = 19 * b2, w3 = 19 * b3, w4 = 19 * b4;
  var (low, high) = _plusProduct(0, 0, a0, b0);
  (low, high) = _plusProduct(low, high, a1, w4);
  (low, high) = _plusProduct(low, high, a2, w3);
  (low, high) = _plusProduct(low, high, a3, w2);
  (low, high) = _plusProduct(low, high, a4, w1);
  final r0 = low & _mask;
  (low, high) = _plusProduct(high + (low >>> 51), 0, a0, b1);
  (low, high) = _plusProduct(low, high, a1, b0);
  (low, high) = _plusProduct(low, high, a2, w4);
  (low, high) = _plusProduct(low, high, a3, w3);
  (low, high) = _plusProduct(low, high, a4, w2);
  final r1 = low & _mask;
  (low, high) = _plusProduct(high + (low >>> 51), 0, a0, b2);
  (low, high) = _plusProduct(low, high, a1, b1);
  (low, high) = _plusProduct(low, high, a2, b0);
  (low, high) = _plusProduct(low, high, a3, w4);
  (low, high) = _plusProduct(low, high, a4, w3);
  final r2 = low & _mask;
  (low, high) = _plusProduct(high + (low >>> 51), 0, a0, b3);
  (low, high) = _plusProduct(low, high, a1, b2);
  (low, high) = _plusProduct(low, high, a2, b1);
  (low, high) = _plusProduct(low, high, a3, b0);
  (low, high) = _plusProduct(low, high, a4, w4);
  final r3 = low & _mask;
  (low, high) = _plusProduct(high + (low >>> 51), 0, a0, b4);
  (low, high) = _plusProduct(low, high, a1, b3);
  (low, high) = _plusProduct(low, high, a2, b2);
  (low, high) = _plusProduct(low, high, a3, b1);
  (low, high) = _plusProduct(low, high, a4, b0);
  final r4 = low & _mask;
  final first = r0 + 19 * (high + (low >>> 51));
  out[0] = first & _mask;
  out[1] = r1 + (first >>> 51);
  out[2] = r2;
  out[3] = r3;
  out[4] = r4;
}

/// Multiplies [a] by itself, and the result by itself, [times] times in all.
void _square(_Number out, _Number a, int times) {
  out.setAll(0, a);
  for (var i = 0; i < times; i++) {
    _squareOnce(out);
  }
}

void _squareOnce(_Number out) {
  final a0 = out[0], a1 = out[1], a2 = out[2], a3 = out[3], a4 = out[4];
  final d0 = 2 * a0, d1 = 2 * a1, d2 = 2 * a2, d3 = 2 * a3;
  final w3 = 19 * a3, w4 = 19 * a4;
  var (low, high) = _plusProduct(0, 0, a0, a0);
  (low, high) = _plusProduct(low, high, d1, w4);
  (low, high) = _plusProduct(low, high, d2, w3);
  final r0 = low & _mask;
  (low, high) = _plusProduct(high + (low >>> 51), 0, d0, a1);
  (low, high) = _plusProduct(low, high, d2, w4);
  (low, high) = _plusProduct(low, high, a3, w3);
  final r1 = low & _mask;
  (low, high) = _plusProduct(high + (low >>> 51), 0, d0, a2);
  (low, high) = _plusProduct(low, high, a1, a1);
  (low, high) = _plusProduct(low, high, d3, w4);
  final r2 = low & _mask;
  (low, high) = _plusProduct(high + (low >>> 51), 0, d0, a3);
  (low, high) = _plusProduct(low, high, d1, a2);
  (low, high) = _plusProduct(low, high, a4, w4);
  final r3 = low & _mask;
  (low, high) = _plusProduct(high + (low >>> 51), 0, d0, a4);
  (low, high) = _plusProduct(low, high, d1, a3);
  (low, high) = _plusProduct(low, high, a2, a2);
  final r4 = low & _mask;
  final first = r0 + 19 * (high + (low >>> 51));
  out[0] = first & _mask;
  out[1] = r1 + (first >>> 51);
  out[2] = r2;
  out[3] = r3;
  out[4] = r4;
}

/// The number that gives one when it is multiplied by [a]: [a] to the power
/// 2^255 − 21.
void _invert(_Number out, _Number a) {
  final x2 = _number(0), x9 = _number(0), x11 = _number(0), t = _number(0);
  _square(x2, a, 1);
  _square(t, x2, 2);
  _multiply(x9, t, a);
  _multiply(x11, x9, x2);
  _square(t, x11, 1);
  // From here `ones` has the power 2^n − 1.
  final ones = _number(0), ten = _number(0), fifty = _number(0);
  _multiply(ones, t, x9);
  void double(int n, _Number by) {
    _square(t, ones, n);
    _multiply(ones, t, by);
  }

  double(5, ones);
  ten.setAll(0, ones);
  double(10, ones);
  double(20, ones);
  double(10, ten);
  fifty.setAll(0, ones);
  double(50, ones);
  double(100, ones);
  double(50, fifty);
  _square(t, ones, 5);
  _multiply(out, t, x11);
  for (final number in [x2, x9, x11, t, ones, ten, fifty]) {
    number.fillRange(0, 5, 0);
  }
}
