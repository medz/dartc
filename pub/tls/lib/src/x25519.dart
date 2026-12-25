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

/// A number modulo 2^255 − 19 as ten limbs with signs. Limb `i` counts
/// 2^⌈25.5 i⌉, so it has 26 bits if `i` is even and 25 if it is odd.
///
/// After [_carry] a limb is within 1.01 · 2^25, or 1.01 · 2^24 if `i` is odd. A
/// sum or a difference of two such numbers may be multiplied as it is: ten
/// products, of which the greatest counts 38 times, stay within 2^60.
typedef _Number = Int64List;

_Number _number(int value) => Int64List(10)..[0] = value;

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
    number.fillRange(0, 10, 0);
  }
  return result;
}

/// The number of the 255 bits at the start of [bytes].
_Number _read(Uint8List bytes) {
  final out = _number(0);
  var bits = 0, held = 0, limb = 0;
  for (var i = 0; i < 32; i++) {
    bits |= bytes[i] << held;
    held += 8;
    final size = 26 - (limb & 1);
    if (held >= size && limb < 10) {
      out[limb++] = bits & (1 << size) - 1;
      bits >>= size;
      held -= size;
    }
  }
  return out;
}

/// The bytes of the least number from zero that equals [a].
Uint8List _write(_Number a) {
  // How many times 2^255 − 19 fits: the part above 2^255 once 19 is added.
  var over = 19 * a[9] + (1 << 24) >> 25;
  for (var i = 0; i < 10; i++) {
    over = a[i] + over >> 26 - (i & 1);
  }
  final bytes = Uint8List(32);
  var bits = 0, held = 0, at = 0, carry = 19 * over;
  for (var i = 0; i < 10; i++) {
    final size = 26 - (i & 1);
    carry += a[i];
    bits |= (carry & (1 << size) - 1) << held;
    carry >>= size;
    for (held += size; held >= 8; held -= 8) {
      bytes[at++] = bits;
      bits >>= 8;
    }
  }
  bytes[at] = bits;
  return bytes;
}

/// Exchanges [a] and [b] if [swap] is one, and not if it is zero.
void _swap(_Number a, _Number b, int swap) {
  for (var i = 0; i < 10; i++) {
    final change = -swap & (a[i] ^ b[i]);
    a[i] ^= change;
    b[i] ^= change;
  }
}

void _addAndSubtract(_Number sum, _Number difference, _Number a, _Number b) {
  for (var i = 0; i < 10; i++) {
    final x = a[i], y = b[i];
    sum[i] = x + y;
    difference[i] = x - y;
  }
}

/// Moves to the next limb what a limb of [out] has too much. What the last one
/// has too much counts 2^255, which equals 19.
void _carry(_Number out) {
  var carry = 0;
  for (var i = 0; i < 10; i += 2) {
    final even = out[i] + carry;
    carry = even + (1 << 25) >> 26;
    out[i] = even - (carry << 26);
    final odd = out[i + 1] + carry;
    carry = odd + (1 << 24) >> 25;
    out[i + 1] = odd - (carry << 25);
  }
  final first = out[0] + 19 * carry;
  carry = first + (1 << 25) >> 26;
  out[0] = first - (carry << 26);
  out[1] += carry;
}

/// Adds to [a] the product of [b] and (486662 − 2) / 4, a constant of the curve.
void _addScaled(_Number out, _Number a, _Number b) {
  for (var i = 0; i < 10; i++) {
    out[i] = a[i] + 121665 * b[i];
  }
  _carry(out);
}

/// Multiplies. Two odd limbs count twice, as each is half a bit short, and what
/// is above 2^255 counts 19 times.
void _multiply(_Number out, _Number a, _Number b) {
  final a0 = a[0], a1 = a[1], a2 = a[2], a3 = a[3], a4 = a[4];
  final a5 = a[5], a6 = a[6], a7 = a[7], a8 = a[8], a9 = a[9];
  final b0 = b[0], b1 = b[1], b2 = b[2], b3 = b[3], b4 = b[4];
  final b5 = b[5], b6 = b[6], b7 = b[7], b8 = b[8], b9 = b[9];
  final d1 = 2 * a1, d3 = 2 * a3, d5 = 2 * a5, d7 = 2 * a7, d9 = 2 * a9;
  final w1 = 19 * b1, w2 = 19 * b2, w3 = 19 * b3, w4 = 19 * b4, w5 = 19 * b5;
  final w6 = 19 * b6, w7 = 19 * b7, w8 = 19 * b8, w9 = 19 * b9;
  final h0 = a0 * b0 + d1 * w9 + a2 * w8 + d3 * w7 + a4 * w6;
  out[0] = h0 + d5 * w5 + a6 * w4 + d7 * w3 + a8 * w2 + d9 * w1;
  final h1 = a0 * b1 + a1 * b0 + a2 * w9 + a3 * w8 + a4 * w7;
  out[1] = h1 + a5 * w6 + a6 * w5 + a7 * w4 + a8 * w3 + a9 * w2;
  final h2 = a0 * b2 + d1 * b1 + a2 * b0 + d3 * w9 + a4 * w8;
  out[2] = h2 + d5 * w7 + a6 * w6 + d7 * w5 + a8 * w4 + d9 * w3;
  final h3 = a0 * b3 + a1 * b2 + a2 * b1 + a3 * b0 + a4 * w9;
  out[3] = h3 + a5 * w8 + a6 * w7 + a7 * w6 + a8 * w5 + a9 * w4;
  final h4 = a0 * b4 + d1 * b3 + a2 * b2 + d3 * b1 + a4 * b0;
  out[4] = h4 + d5 * w9 + a6 * w8 + d7 * w7 + a8 * w6 + d9 * w5;
  final h5 = a0 * b5 + a1 * b4 + a2 * b3 + a3 * b2 + a4 * b1;
  out[5] = h5 + a5 * b0 + a6 * w9 + a7 * w8 + a8 * w7 + a9 * w6;
  final h6 = a0 * b6 + d1 * b5 + a2 * b4 + d3 * b3 + a4 * b2;
  out[6] = h6 + d5 * b1 + a6 * b0 + d7 * w9 + a8 * w8 + d9 * w7;
  final h7 = a0 * b7 + a1 * b6 + a2 * b5 + a3 * b4 + a4 * b3;
  out[7] = h7 + a5 * b2 + a6 * b1 + a7 * b0 + a8 * w9 + a9 * w8;
  final h8 = a0 * b8 + d1 * b7 + a2 * b6 + d3 * b5 + a4 * b4;
  out[8] = h8 + d5 * b3 + a6 * b2 + d7 * b1 + a8 * b0 + d9 * w9;
  final h9 = a0 * b9 + a1 * b8 + a2 * b7 + a3 * b6 + a4 * b5;
  out[9] = h9 + a5 * b4 + a6 * b3 + a7 * b2 + a8 * b1 + a9 * b0;
  _carry(out);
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
  final a5 = out[5], a6 = out[6], a7 = out[7], a8 = out[8], a9 = out[9];
  final d0 = 2 * a0, d1 = 2 * a1, d2 = 2 * a2, d3 = 2 * a3, d4 = 2 * a4;
  final d5 = 2 * a5, d6 = 2 * a6, d7 = 2 * a7, d8 = 2 * a8;
  final w6 = 19 * a6, w7 = 19 * a7, w8 = 19 * a8, w9 = 19 * a9;
  final v5 = 38 * a5, v7 = 38 * a7, v9 = 38 * a9;
  final h0 = a0 * a0 + d1 * v9 + d2 * w8 + d3 * v7 + d4 * w6;
  out[0] = h0 + a5 * v5;
  out[1] = d0 * a1 + d2 * w9 + d3 * w8 + d4 * w7 + d5 * w6;
  final h2 = d0 * a2 + a1 * d1 + d3 * v9 + d4 * w8 + d5 * v7;
  out[2] = h2 + a6 * w6;
  out[3] = d0 * a3 + d1 * a2 + d4 * w9 + d5 * w8 + d6 * w7;
  final h4 = d0 * a4 + d1 * d3 + a2 * a2 + d5 * v9 + d6 * w8;
  out[4] = h4 + a7 * v7;
  out[5] = d0 * a5 + d1 * a4 + d2 * a3 + d6 * w9 + d7 * w8;
  final h6 = d0 * a6 + d1 * d5 + d2 * a4 + a3 * d3 + d7 * v9;
  out[6] = h6 + a8 * w8;
  out[7] = d0 * a7 + d1 * a6 + d2 * a5 + d3 * a4 + d8 * w9;
  final h8 = d0 * a8 + d1 * d7 + d2 * a6 + d3 * d5 + a4 * a4;
  out[8] = h8 + a9 * v9;
  out[9] = d0 * a9 + d1 * a8 + d2 * a7 + d3 * a6 + d4 * a5;
  _carry(out);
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
    number.fillRange(0, 10, 0);
  }
}
