/// The cipher ChaCha20-Poly1305 of
/// [RFC 8439](https://www.rfc-editor.org/rfc/rfc8439).
///
/// Its words come from bytes in the order of the processor. All processors that
/// Dart runs on put the lowest byte first, as the cipher does.
library;

import 'dart:typed_data';

import 'aead.dart';

final class ChaCha20Poly1305(Uint8List key) extends Aead {
  /// Constants, the key, the number of the next block and the nonce.
  final _state = Uint32List(16);

  this {
    assert(key.length == 32);
    _state
      ..[0] = 0x61707865
      ..[1] = 0x3320646e
      ..[2] = 0x79622d32
      ..[3] = 0x6b206574;
    Uint8List.sublistView(_state).setAll(16, key);
  }

  void _start(Uint8List nonce, int block) {
    assert(nonce.length == Aead.nonceBytes);
    _state[12] = block;
    Uint8List.sublistView(_state).setAll(52, nonce);
  }

  void _encrypt(Uint8List nonce, Uint8List buffer, int length) {
    _start(nonce, 1);
    _chacha20(_state, Uint32List.sublistView(buffer), length + 63 >> 6);
    buffer.fillRange(length, buffer.length, 0);
  }

  @override
  Uint8List apply(
    Uint8List nonce,
    Uint8List additional,
    Uint8List buffer,
    int length, {
    required bool opens,
  }) {
    if (!opens) _encrypt(nonce, buffer, length);
    // The first block of the cipher is a key for one tag.
    final key = Uint32List(16);
    _start(nonce, 0);
    _chacha20(_state, key, 1);
    final words = _polynomial(key);
    final aside = Uint8List(additional.length + 15 & -16)
      ..setAll(0, additional);
    _poly1305(words, ByteData.sublistView(aside), aside.length);
    _poly1305(words, ByteData.sublistView(buffer), length + 15 & -16);
    final lengths = ByteData(16)
      ..setUint64(0, additional.length, Endian.little)
      ..setUint64(8, length, Endian.little);
    _poly1305(words, lengths, 16);
    final tag = _tag(words, key);
    if (opens) _encrypt(nonce, buffer, length);
    key.fillRange(0, key.length, 0);
    words.fillRange(0, words.length, 0);
    return tag;
  }

  @override
  void clear() => _state.fillRange(0, _state.length, 0);
}

const _word = 0xffffffff;

/// Combines the next [blocks] blocks that [state] gives with those of [data].
void _chacha20(Uint32List state, Uint32List data, int blocks) {
  for (var at = 0; at < 16 * blocks; at += 16) {
    var a0 = state[0], a1 = state[1], a2 = state[2], a3 = state[3];
    var b0 = state[4], b1 = state[5], b2 = state[6], b3 = state[7];
    var c0 = state[8], c1 = state[9], c2 = state[10], c3 = state[11];
    var d0 = state[12], d1 = state[13], d2 = state[14], d3 = state[15];
    for (var i = 0; i < 10; i++) {
      // A quarter round on each column.
      d0 = _turn(d0 ^ (a0 = a0 + b0 & _word), 16);
      b0 = _turn(b0 ^ (c0 = c0 + d0 & _word), 20);
      d0 = _turn(d0 ^ (a0 = a0 + b0 & _word), 24);
      b0 = _turn(b0 ^ (c0 = c0 + d0 & _word), 25);
      d1 = _turn(d1 ^ (a1 = a1 + b1 & _word), 16);
      b1 = _turn(b1 ^ (c1 = c1 + d1 & _word), 20);
      d1 = _turn(d1 ^ (a1 = a1 + b1 & _word), 24);
      b1 = _turn(b1 ^ (c1 = c1 + d1 & _word), 25);
      d2 = _turn(d2 ^ (a2 = a2 + b2 & _word), 16);
      b2 = _turn(b2 ^ (c2 = c2 + d2 & _word), 20);
      d2 = _turn(d2 ^ (a2 = a2 + b2 & _word), 24);
      b2 = _turn(b2 ^ (c2 = c2 + d2 & _word), 25);
      d3 = _turn(d3 ^ (a3 = a3 + b3 & _word), 16);
      b3 = _turn(b3 ^ (c3 = c3 + d3 & _word), 20);
      d3 = _turn(d3 ^ (a3 = a3 + b3 & _word), 24);
      b3 = _turn(b3 ^ (c3 = c3 + d3 & _word), 25);
      // The same on the diagonals.
      d3 = _turn(d3 ^ (a0 = a0 + b1 & _word), 16);
      b1 = _turn(b1 ^ (c2 = c2 + d3 & _word), 20);
      d3 = _turn(d3 ^ (a0 = a0 + b1 & _word), 24);
      b1 = _turn(b1 ^ (c2 = c2 + d3 & _word), 25);
      d0 = _turn(d0 ^ (a1 = a1 + b2 & _word), 16);
      b2 = _turn(b2 ^ (c3 = c3 + d0 & _word), 20);
      d0 = _turn(d0 ^ (a1 = a1 + b2 & _word), 24);
      b2 = _turn(b2 ^ (c3 = c3 + d0 & _word), 25);
      d1 = _turn(d1 ^ (a2 = a2 + b3 & _word), 16);
      b3 = _turn(b3 ^ (c0 = c0 + d1 & _word), 20);
      d1 = _turn(d1 ^ (a2 = a2 + b3 & _word), 24);
      b3 = _turn(b3 ^ (c0 = c0 + d1 & _word), 25);
      d2 = _turn(d2 ^ (a3 = a3 + b0 & _word), 16);
      b0 = _turn(b0 ^ (c1 = c1 + d2 & _word), 20);
      d2 = _turn(d2 ^ (a3 = a3 + b0 & _word), 24);
      b0 = _turn(b0 ^ (c1 = c1 + d2 & _word), 25);
    }
    data
      ..[at] ^= a0 + state[0]
      ..[at + 1] ^= a1 + state[1]
      ..[at + 2] ^= a2 + state[2]
      ..[at + 3] ^= a3 + state[3]
      ..[at + 4] ^= b0 + state[4]
      ..[at + 5] ^= b1 + state[5]
      ..[at + 6] ^= b2 + state[6]
      ..[at + 7] ^= b3 + state[7]
      ..[at + 8] ^= c0 + state[8]
      ..[at + 9] ^= c1 + state[9]
      ..[at + 10] ^= c2 + state[10]
      ..[at + 11] ^= c3 + state[11]
      ..[at + 12] ^= d0 + state[12]
      ..[at + 13] ^= d1 + state[13]
      ..[at + 14] ^= d2 + state[14]
      ..[at + 15] ^= d3 + state[15];
    state[12]++;
  }
}

/// [x], of 32 bits, turned right by [n].
@pragma('vm:prefer-inline')
int _turn(int x, int n) => x >>> n | x << 32 - n & _word;

const _limb = 0x3ffffff;

/// What [_poly1305] keeps, for the point in the first 16 bytes of [key]: the
/// five limbs of the point and of the sum so far, of 26 bits each.
Uint32List _polynomial(Uint32List key) {
  final k0 = key[0], k1 = key[1], k2 = key[2], k3 = key[3];
  return Uint32List(10)
    ..[0] = k0 & 0x3ffffff
    ..[1] = (k1 << 6 | k0 >>> 26) & 0x3ffff03
    ..[2] = (k2 << 12 | k1 >>> 20) & 0x3ffc0ff
    ..[3] = (k3 << 18 | k2 >>> 14) & 0x3f03fff
    ..[4] = k3 >>> 8 & 0x00fffff;
}

/// For each block of 16 bytes of [data] below [end], adds it to the sum in
/// [words] and multiplies by the point, modulo 2^130 − 5.
///
/// A limb of the sum is below 2^28 when it is multiplied, one of the point
/// below 2^26 and five times it below 2^29, so five products are below 2^60.
void _poly1305(Uint32List words, ByteData data, int end) {
  final r0 = words[0], r1 = words[1], r2 = words[2];
  final r3 = words[3], r4 = words[4];
  // What is above 2^130 counts five times.
  final s1 = 5 * r1, s2 = 5 * r2, s3 = 5 * r3, s4 = 5 * r4;
  var h0 = words[5], h1 = words[6], h2 = words[7], h3 = words[8], h4 = words[9];
  for (var at = 0; at < end; at += 16) {
    final m0 = data.getUint32(at, Endian.little);
    final m1 = data.getUint32(at + 4, Endian.little);
    final m2 = data.getUint32(at + 8, Endian.little);
    final m3 = data.getUint32(at + 12, Endian.little);
    h0 += m0 & _limb;
    h1 += (m1 << 6 | m0 >>> 26) & _limb;
    h2 += (m2 << 12 | m1 >>> 20) & _limb;
    h3 += (m3 << 18 | m2 >>> 14) & _limb;
    h4 += m3 >>> 8 | 1 << 24;
    final p0 = h0 * r0 + h1 * s4 + h2 * s3 + h3 * s2 + h4 * s1;
    final p1 = h0 * r1 + h1 * r0 + h2 * s4 + h3 * s3 + h4 * s2 + (p0 >>> 26);
    final p2 = h0 * r2 + h1 * r1 + h2 * r0 + h3 * s4 + h4 * s3 + (p1 >>> 26);
    final p3 = h0 * r3 + h1 * r2 + h2 * r1 + h3 * r0 + h4 * s4 + (p2 >>> 26);
    final p4 = h0 * r4 + h1 * r3 + h2 * r2 + h3 * r1 + h4 * r0 + (p3 >>> 26);
    final low = (p0 & _limb) + 5 * (p4 >>> 26);
    h0 = low & _limb;
    h1 = (p1 & _limb) + (low >>> 26);
    h2 = p2 & _limb;
    h3 = p3 & _limb;
    h4 = p4 & _limb;
  }
  words
    ..[5] = h0
    ..[6] = h1
    ..[7] = h2
    ..[8] = h3
    ..[9] = h4;
}

/// The tag for the sum in [words]: its remainder modulo 2^130 − 5, plus the
/// second 16 bytes of [key], modulo 2^128.
Uint8List _tag(Uint32List words, Uint32List key) {
  var h0 = words[5], h1 = words[6], h2 = words[7], h3 = words[8], h4 = words[9];
  h2 += h1 >>> 26;
  h3 += h2 >>> 26;
  h4 += h3 >>> 26;
  h0 += 5 * (h4 >>> 26);
  h1 = (h1 & _limb) + (h0 >>> 26);
  h0 &= _limb;
  h2 &= _limb;
  h3 &= _limb;
  h4 &= _limb;
  // The remainder is the sum, or the sum less 2^130 − 5 if that is not
  // negative.
  final g0 = h0 + 5;
  final g1 = h1 + (g0 >>> 26);
  final g2 = h2 + (g1 >>> 26);
  final g3 = h3 + (g2 >>> 26);
  final g4 = h4 + (g3 >>> 26) - (1 << 26);
  final less = g4 >> 63;
  h0 = h0 & less | g0 & _limb & ~less;
  h1 = h1 & less | g1 & _limb & ~less;
  h2 = h2 & less | g2 & _limb & ~less;
  h3 = h3 & less | g3 & _limb & ~less;
  h4 = h4 & less | g4 & _limb & ~less;
  final t0 = (h0 | h1 << 26 & _word) + key[4];
  final t1 = (h1 >>> 6 | h2 << 20 & _word) + key[5] + (t0 >>> 32);
  final t2 = (h2 >>> 12 | h3 << 14 & _word) + key[6] + (t1 >>> 32);
  final t3 = (h3 >>> 18 | h4 << 8 & _word) + key[7] + (t2 >>> 32);
  return Uint8List.sublistView(
    Uint32List(4)
      ..[0] = t0
      ..[1] = t1
      ..[2] = t2
      ..[3] = t3,
  );
}
