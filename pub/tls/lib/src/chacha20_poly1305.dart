/// The cipher ChaCha20-Poly1305 of
/// [RFC 8439](https://www.rfc-editor.org/rfc/rfc8439).
///
/// Its words come from bytes in the order of the processor. All processors that
/// Dart runs on put the lowest byte first, as the cipher does.
library;

import 'dart:typed_data';

import 'aead.dart';

final class ChaCha20Poly1305(Uint8List key) extends Aead {
  /// Constants, the key, the number of a block and the nonce. Each word is there
  /// for four blocks that follow one another, whose numbers differ.
  final _state = Int32x4List(16);

  this {
    if (key.length != 32) throw ArgumentError('A key has 32 bytes.');
    _state
      ..[0] = Int32x4.splat(0x61707865)
      ..[1] = Int32x4.splat(0x3320646e)
      ..[2] = Int32x4.splat(0x79622d32)
      ..[3] = Int32x4.splat(0x6b206574);
    _put(4, key);
  }

  /// Makes [bytes] the words of the state from [at] on.
  void _put(int at, Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i < bytes.length; i += 4) {
      _state[at + (i >> 2)] = Int32x4.splat(data.getInt32(i, Endian.little));
    }
  }

  /// Combines the text in [buffer] with the blocks after the first one, of which
  /// [start] has three.
  void _encrypt(Int32x4List start, Uint8List buffer, int length) {
    final data = Int32x4List.sublistView(buffer);
    for (var i = 0; i < 12; i++) {
      data[i] ^= start[4 + i];
    }
    for (var at = 12; at << 4 < length; at += 16) {
      _chacha20(_state, data, at);
    }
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
    _state[12] = Int32x4(0, 1, 2, 3);
    _put(13, nonce);
    final start = Int32x4List(16);
    _chacha20(_state, start, 0);
    if (!opens) _encrypt(start, buffer, length);
    // The first block of the cipher is a key for one tag.
    final key = Uint32List.sublistView(start, 0, 4);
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
    if (opens) _encrypt(start, buffer, length);
    start.fillRange(0, start.length, Int32x4.splat(0));
    words.fillRange(0, words.length, 0);
    return tag;
  }

  @override
  void erase() => _state.fillRange(0, _state.length, Int32x4.splat(0));
}

const _word = 0xffffffff;

/// Combines 16 vectors of [data] from [at] on with the next four blocks that
/// [state] gives. A variable has one word of each of them.
void _chacha20(Int32x4List state, Int32x4List data, int at) {
  // The bits that a turn to the left brings to the right.
  final m16 = Int32x4.splat(0xffff), m12 = Int32x4.splat(0xfff);
  final m8 = Int32x4.splat(0xff), m7 = Int32x4.splat(0x7f);
  var a0 = state[0], a1 = state[1], a2 = state[2], a3 = state[3];
  var b0 = state[4], b1 = state[5], b2 = state[6], b3 = state[7];
  var c0 = state[8], c1 = state[9], c2 = state[10], c3 = state[11];
  var d0 = state[12], d1 = state[13], d2 = state[14], d3 = state[15];
  for (var i = 0; i < 10; i++) {
    // A quarter round on each column.
    d0 = _turn(d0 ^ (a0 += b0), 16, m16);
    b0 = _turn(b0 ^ (c0 += d0), 12, m12);
    d0 = _turn(d0 ^ (a0 += b0), 8, m8);
    b0 = _turn(b0 ^ (c0 += d0), 7, m7);
    d1 = _turn(d1 ^ (a1 += b1), 16, m16);
    b1 = _turn(b1 ^ (c1 += d1), 12, m12);
    d1 = _turn(d1 ^ (a1 += b1), 8, m8);
    b1 = _turn(b1 ^ (c1 += d1), 7, m7);
    d2 = _turn(d2 ^ (a2 += b2), 16, m16);
    b2 = _turn(b2 ^ (c2 += d2), 12, m12);
    d2 = _turn(d2 ^ (a2 += b2), 8, m8);
    b2 = _turn(b2 ^ (c2 += d2), 7, m7);
    d3 = _turn(d3 ^ (a3 += b3), 16, m16);
    b3 = _turn(b3 ^ (c3 += d3), 12, m12);
    d3 = _turn(d3 ^ (a3 += b3), 8, m8);
    b3 = _turn(b3 ^ (c3 += d3), 7, m7);
    // The same on the diagonals.
    d3 = _turn(d3 ^ (a0 += b1), 16, m16);
    b1 = _turn(b1 ^ (c2 += d3), 12, m12);
    d3 = _turn(d3 ^ (a0 += b1), 8, m8);
    b1 = _turn(b1 ^ (c2 += d3), 7, m7);
    d0 = _turn(d0 ^ (a1 += b2), 16, m16);
    b2 = _turn(b2 ^ (c3 += d0), 12, m12);
    d0 = _turn(d0 ^ (a1 += b2), 8, m8);
    b2 = _turn(b2 ^ (c3 += d0), 7, m7);
    d1 = _turn(d1 ^ (a2 += b3), 16, m16);
    b3 = _turn(b3 ^ (c0 += d1), 12, m12);
    d1 = _turn(d1 ^ (a2 += b3), 8, m8);
    b3 = _turn(b3 ^ (c0 += d1), 7, m7);
    d2 = _turn(d2 ^ (a3 += b0), 16, m16);
    b0 = _turn(b0 ^ (c1 += d2), 12, m12);
    d2 = _turn(d2 ^ (a3 += b0), 8, m8);
    b0 = _turn(b0 ^ (c1 += d2), 7, m7);
  }
  _combine(
    data,
    at,
    a0 + state[0],
    a1 + state[1],
    a2 + state[2],
    a3 + state[3],
  );
  _combine(
    data,
    at + 1,
    b0 + state[4],
    b1 + state[5],
    b2 + state[6],
    b3 + state[7],
  );
  _combine(
    data,
    at + 2,
    c0 + state[8],
    c1 + state[9],
    c2 + state[10],
    c3 + state[11],
  );
  _combine(
    data,
    at + 3,
    d0 + state[12],
    d1 + state[13],
    d2 + state[14],
    d3 + state[15],
  );
  state[12] += Int32x4.splat(4);
}

/// The words of [x] turned left by [n]. [mask] has the lowest [n] bits. With it,
/// `>>` does the same as `>>>`, for which the Dart VM has no instruction.
@pragma('vm:prefer-inline')
Int32x4 _turn(Int32x4 x, int n, Int32x4 mask) => x << n | x >> 32 - n & mask;

/// Combines four words of each of four blocks with [data], where the first
/// block has its words [at] a vector, and the next one four vectors later. The
/// first words of all blocks are in [a], the second ones in [b], and so on.
@pragma('vm:prefer-inline')
void _combine(
  Int32x4List data,
  int at,
  Int32x4 a,
  Int32x4 b,
  Int32x4 c,
  Int32x4 d,
) {
  final ab = a.shuffleMix(b, Int32x4.xyxy), cd = c.shuffleMix(d, Int32x4.xyxy);
  final ba = a.shuffleMix(b, Int32x4.zwzw), dc = c.shuffleMix(d, Int32x4.zwzw);
  data
    ..[at] ^= ab.shuffleMix(cd, Int32x4.xzxz)
    ..[at + 4] ^= ab.shuffleMix(cd, Int32x4.ywyw)
    ..[at + 8] ^= ba.shuffleMix(dc, Int32x4.xzxz)
    ..[at + 12] ^= ba.shuffleMix(dc, Int32x4.ywyw);
}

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
