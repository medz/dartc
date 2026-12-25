/// The cipher AES-GCM of
/// [NIST SP 800-38D](https://doi.org/10.6028/NIST.SP.800-38D), with keys of 128
/// and 256 bits.
///
/// Tables would show the key in the caches. Here every bit is computed.
library;

import 'dart:typed_data';

import 'aead.dart';

final class AesGcm(Uint8List key) extends Aead {
  /// The keys of the rounds, eight words each as [_encrypt] wants them.
  final _keys = _schedule(key);

  /// What multiplies the sum of the tag, as [_hash] wants it.
  late final _factors = _factorsOf(_keys);

  @override
  Uint8List apply(
    Uint8List nonce,
    Uint8List additional,
    Uint8List buffer,
    int length, {
    required bool opens,
  }) {
    final counter = Uint32List(4);
    Uint8List.sublistView(counter).setAll(0, nonce);
    // The first block hides the tag, and the text starts with the second.
    final mask = Uint32List(16);
    counter[3] = 1;
    _encrypt(_keys, counter, mask, 0, 16);
    final sum = Int64List(2);
    final aside = Uint8List(additional.length + 15 & -16)
      ..setAll(0, additional);
    _hash(_factors, sum, ByteData.sublistView(aside), 0, aside.length);
    final data = ByteData.sublistView(buffer);
    final words = Uint32List.sublistView(buffer);
    counter[3] = 2;
    final whole = length & -64;
    _apply(_keys, _factors, counter, sum, words, data, whole, opens: opens);
    final end = length + 15 & -16;
    if (opens) _hash(_factors, sum, data, whole, end);
    if (whole < length) {
      _encrypt(_keys, counter, words, whole >> 2, whole + 64 >> 2);
      buffer.fillRange(length, whole + 64, 0);
    }
    if (!opens) _hash(_factors, sum, data, whole, end);
    final lengths = ByteData(16)
      ..setUint64(0, 8 * additional.length)
      ..setUint64(8, 8 * length);
    _hash(_factors, sum, lengths, 0, 16);
    final tag = Uint8List(Aead.tagBytes);
    ByteData.sublistView(tag)
      ..setInt64(0, sum[1])
      ..setInt64(8, sum[0]);
    final hidden = Uint8List.sublistView(mask);
    for (var i = 0; i < tag.length; i++) {
      tag[i] ^= hidden[i];
    }
    hidden.fillRange(0, hidden.length, 0);
    sum.fillRange(0, sum.length, 0);
    return tag;
  }

  @override
  void erase() {
    _keys.fillRange(0, _keys.length, 0);
    _factors.fillRange(0, _factors.length, 0);
  }
}

/// Hides the text in the bytes of [words] below [end], a multiple of 64, or
/// shows it if [opens], and hashes what is hidden into [sum]. [data] has the
/// same bytes as [words].
void _apply(
  Int64List keys,
  Int64List factors,
  Uint32List counter,
  Int64List sum,
  Uint32List words,
  ByteData data,
  int end, {
  required bool opens,
}) {
  // Hashing what was just written, or is about to be read, finds it nearby.
  for (var at = 0; at < end; at += 64) {
    if (opens) _hash(factors, sum, data, at, at + 64);
    _encrypt(keys, counter, words, at >> 2, at + 64 >> 2);
    if (!opens) _hash(factors, sum, data, at, at + 64);
  }
}

// AES, for four blocks at once. Their bits are in eight words of 64 bits: word
// `i` has bit `i` of each byte, that of the byte in a row and a column of a
// block at bit 16 · row + 4 · column + block.

/// All ones in the words of the bits of 0x63, which the substitution adds to
/// each byte. The keys of the rounds contain it instead.
const _added = [-1, -1, 0, 0, 0, -1, -1, 0];

/// The keys of the rounds for [key].
Int64List _schedule(Uint8List key) {
  if (key.length != 16 && key.length != 32) {
    throw ArgumentError('A key has 16 or 32 bytes.');
  }
  final given = key.length >> 2, rounds = given + 6;
  final words = Uint32List(4 * (rounds + 1));
  Uint8List.sublistView(words).setAll(0, key);
  // One round for a block of four equal columns substitutes the bytes of one.
  final none = Int64List(16)..setAll(8, _added);
  final block = Uint32List(16), bits = Int64List(8);
  var constant = 1;
  for (var i = given; i < words.length; i++) {
    var word = words[i - 1];
    final first = i & given - 1 == 0;
    if (first || i & 7 == 4 && given == 8) {
      block.fillRange(0, 16, word);
      _pack(block, bits);
      _rounds(none, bits);
      block.fillRange(0, 16, 0);
      _unpack(bits, block, 0);
      word = block[0];
      if (first) {
        word = word >>> 8 ^ word << 24 ^ constant;
        constant = constant << 1 ^ (constant >> 7) * 0x11b;
      }
    }
    words[i] = words[i - given] ^ word;
  }
  final keys = Int64List(2 * words.length);
  for (var at = 0; at < words.length; at += 4) {
    for (var i = 0; i < 16; i++) {
      block[i] = words[at + (i & 3)];
    }
    _pack(block, bits);
    for (var i = 0; i < 8; i++) {
      keys[2 * at + i] = at == 0 ? bits[i] : bits[i] ^ _added[i];
    }
  }
  words.fillRange(0, words.length, 0);
  block.fillRange(0, 16, 0);
  bits.fillRange(0, 8, 0);
  return keys;
}

/// Combines the words of [data] from [start] to [end] with the encrypted blocks
/// from [counter] on, whose last word counts them.
void _encrypt(
  Int64List keys,
  Uint32List counter,
  Uint32List data,
  int start,
  int end,
) {
  final blocks = Uint32List(16), bits = Int64List(8);
  for (var at = start; at < end; at += 16) {
    for (var i = 0; i < 16; i += 4) {
      final count = counter[3]++;
      blocks[i] = counter[0];
      blocks[i + 1] = counter[1];
      blocks[i + 2] = counter[2];
      blocks[i + 3] =
          count >>> 24 |
          count >>> 8 & 0xff00 |
          count << 8 & 0xff0000 |
          count << 24;
    }
    _pack(blocks, bits);
    _rounds(keys, bits);
    _unpack(bits, data, at);
  }
  bits.fillRange(0, 8, 0);
}

/// Puts the bits of four [blocks] where [_rounds] wants them.
void _pack(Uint32List blocks, Int64List bits) {
  for (var i = 0; i < 4; i++) {
    for (var j = 0; j < 2; j++) {
      bits[i + 4 * j] =
          _spread(blocks[4 * i + j]) | _spread(blocks[4 * i + j + 2]) << 8;
    }
  }
  _transpose(bits);
}

/// Combines the 16 words of [data] from [at] with the blocks whose bits
/// [_pack] would put into [bits].
void _unpack(Int64List bits, Uint32List data, int at) {
  _transpose(bits);
  for (var i = 0; i < 4; i++) {
    for (var j = 0; j < 2; j++) {
      final word = bits[i + 4 * j];
      data[at + 4 * i + j] ^= _gather(word);
      data[at + 4 * i + j + 2] ^= _gather(word >>> 8);
    }
  }
}

/// The four bytes of [x] with a byte of zeros after each.
int _spread(int x) {
  final pairs = (x | x << 16) & 0x0000ffff0000ffff;
  return (pairs | pairs << 8) & 0x00ff00ff00ff00ff;
}

/// Every second byte of [x], from the lowest.
int _gather(int x) {
  final bytes = x & 0x00ff00ff00ff00ff;
  final pairs = (bytes | bytes >>> 8) & 0x0000ffff0000ffff;
  return pairs | pairs >>> 16;
}

/// Exchanges bit `j` of each byte of word `i` with bit `i` of that byte of word
/// `j`.
void _transpose(Int64List bits) {
  for (var i = 0; i < 8; i += 2) {
    final a = bits[i], b = bits[i + 1];
    final change = (a >>> 1 ^ b) & 0x5555555555555555;
    bits[i] = a ^ change << 1;
    bits[i + 1] = b ^ change;
  }
  for (var i = 0; i < 6; i += i & 1 == 0 ? 1 : 3) {
    final a = bits[i], b = bits[i + 2];
    final change = (a >>> 2 ^ b) & 0x3333333333333333;
    bits[i] = a ^ change << 2;
    bits[i + 2] = b ^ change;
  }
  for (var i = 0; i < 4; i++) {
    final a = bits[i], b = bits[i + 4];
    final change = (a >>> 4 ^ b) & 0x0f0f0f0f0f0f0f0f;
    bits[i] = a ^ change << 4;
    bits[i + 4] = b ^ change;
  }
}

/// Encrypts the blocks in [bits] with [keys], eight words for each round and
/// eight before the first.
///
/// The substitution is the circuit of Boyar and Peralta,
/// https://eprint.iacr.org/2009/191, without its last inversions.
void _rounds(Int64List keys, Int64List bits) {
  for (var i = 0; i < 8; i++) {
    bits[i] ^= keys[i];
  }
  for (var at = 8; at < keys.length; at += 8) {
    final x0 = bits[7], x1 = bits[6], x2 = bits[5], x3 = bits[4];
    final x4 = bits[3], x5 = bits[2], x6 = bits[1], x7 = bits[0];
    final y14 = x3 ^ x5, y13 = x0 ^ x6, y9 = x0 ^ x3, y8 = x0 ^ x5;
    final t0 = x1 ^ x2, y1 = t0 ^ x7, y4 = y1 ^ x3, y12 = y13 ^ y14;
    final y2 = y1 ^ x0, y5 = y1 ^ x6, y3 = y5 ^ y8, t1 = x4 ^ y12;
    final y15 = t1 ^ x5, y20 = t1 ^ x1, y6 = y15 ^ x7, y10 = y15 ^ t0;
    final y11 = y20 ^ y9, y7 = x7 ^ y11, y17 = y10 ^ y11, y19 = y10 ^ y8;
    final y16 = t0 ^ y11, y21 = y13 ^ y16, y18 = x0 ^ y16;
    final t2 = y12 & y15, t4 = y3 & y6 ^ t2, t6 = y4 & x7 ^ t2;
    final t7 = y13 & y16, t9 = y5 & y1 ^ t7, t11 = y2 & y7 ^ t7;
    final t12 = y9 & y11, t14 = y14 & y17 ^ t12, t16 = y8 & y10 ^ t12;
    final t21 = t4 ^ t14 ^ y20, t22 = t6 ^ t16 ^ y19;
    final t23 = t9 ^ t14 ^ y21, t24 = t11 ^ t16 ^ y18;
    final t25 = t21 ^ t22, t26 = t21 & t23, t27 = t24 ^ t26;
    final t29 = t25 & t27 ^ t22, t33 = (t22 ^ t26) & (t23 ^ t24) ^ t24;
    final t36 = t24 & (t27 ^ t33), t37 = t36 ^ t23 ^ t33;
    final t40 = t25 ^ t29 & (t27 ^ t36), t41 = t40 ^ t37, t42 = t29 ^ t33;
    final t43 = t29 ^ t40, t44 = t33 ^ t37, t45 = t42 ^ t41;
    final z2 = t33 & x7, z3 = t43 & y16, z4 = t40 & y1, z5 = t29 & y7;
    final z10 = t37 & y3, z12 = t43 & y13, z16 = t45 & y14;
    final t46 = t42 & y9 ^ z16, t48 = z5 ^ t40 & y5, t53 = t44 & y15 ^ z3;
    final t54 = t42 & y11 ^ t45 & y17, t57 = z2 ^ z12 ^ t53;
    final t58 = z4 ^ t46, t59 = z3 ^ t54, t60 = t46 ^ t57;
    final t62 = t45 & y17 ^ t41 & y10 ^ t58, t63 = t44 & y12 ^ z10 ^ t58;
    final t64 = z4 ^ t59, t66 = t37 & y6 ^ t63;
    final t65 = t29 & y2 ^ t57 ^ t62, s3 = t53 ^ t66;
    // Turns row `i` of each block left by `i` columns, then mixes the rows of
    // each column except in the last round.
    final a0 = _turnRows(t48 ^ t60), a1 = _turnRows(z12 ^ t48 ^ t62);
    final a2 = _turnRows(t37 & y3 ^ t33 & y4 ^ t65);
    final a3 = _turnRows(z2 ^ z5 ^ t66), a4 = _turnRows(s3);
    final a5 = _turnRows(z16 ^ t41 & y8 ^ t64 ^ t65);
    final a6 = _turnRows(t64 ^ s3), a7 = _turnRows(t59 ^ t63);
    var b0 = 0, b1 = 0, b2 = 0, b3 = 0, b4 = 0, b5 = 0, b6 = 0, b7 = 0;
    if (at + 8 < keys.length) {
      b0 = _withNextRow(a0);
      b1 = _withNextRow(a1);
      b2 = _withNextRow(a2);
      b3 = _withNextRow(a3);
      b4 = _withNextRow(a4);
      b5 = _withNextRow(a5);
      b6 = _withNextRow(a6);
      b7 = _withNextRow(a7);
    }
    bits
      ..[0] = keys[at] ^ a0 ^ b7 ^ _twice(b0)
      ..[1] = keys[at + 1] ^ a1 ^ b0 ^ b7 ^ _twice(b1)
      ..[2] = keys[at + 2] ^ a2 ^ b1 ^ _twice(b2)
      ..[3] = keys[at + 3] ^ a3 ^ b2 ^ b7 ^ _twice(b3)
      ..[4] = keys[at + 4] ^ a4 ^ b3 ^ b7 ^ _twice(b4)
      ..[5] = keys[at + 5] ^ a5 ^ b4 ^ _twice(b5)
      ..[6] = keys[at + 6] ^ a6 ^ b5 ^ _twice(b6)
      ..[7] = keys[at + 7] ^ a7 ^ b6 ^ _twice(b7);
  }
}

/// Turns row `i`, the sixteen bits of [x] from 16 · `i`, by `i` columns.
@pragma('vm:prefer-inline')
int _turnRows(int x) {
  final change = (x >>> 8 ^ x) & 0x00ff00ff00000000;
  final two = x ^ change ^ change << 8;
  return two & 0x0000ffff0000ffff |
      two >>> 4 & 0x0fff00000fff0000 |
      two << 12 & 0xf0000000f0000000;
}

/// The sum of each row of [x] and the next one.
@pragma('vm:prefer-inline')
int _withNextRow(int x) => x ^ (x >>> 16 | x << 48);

/// The sum of each row of [x] and the one after the next.
@pragma('vm:prefer-inline')
int _twice(int x) => x ^ (x >>> 32 | x << 32);

// GHASH. A number is a polynomial modulo x^128 + x^7 + x^2 + x + 1. The first
// bit of a block is its lowest coefficient, and the highest bit of its word.

/// For the hash key H, which is the encrypted block of zeros, both of its words,
/// their sum, and the three with their bits reversed. Each is split in four
/// parts by [_product].
Int64List _factorsOf(Int64List keys) {
  final block = Uint32List(16), bits = Int64List(8);
  _pack(block, bits);
  _rounds(keys, bits);
  _unpack(bits, block, 0);
  final data = ByteData.sublistView(block);
  final high = data.getInt64(0), low = data.getInt64(8);
  final factors = Int64List(24);
  var at = 0;
  for (final word in [
    low,
    high,
    low ^ high,
    _reversed(low),
    _reversed(high),
    _reversed(low ^ high),
  ]) {
    for (var i = 0; i < 4; i++) {
      factors[at++] = word & _every4th << i;
    }
  }
  block.fillRange(0, 16, 0);
  bits.fillRange(0, 8, 0);
  return factors;
}

/// Adds each block of [data] from [start] to [end] to [sum], and multiplies it
/// by H.
void _hash(
  Int64List factors,
  Int64List sum,
  ByteData data,
  int start,
  int end,
) {
  final f = factors;
  var low = sum[0], high = sum[1];
  for (var at = start; at < end; at += 16) {
    high ^= data.getInt64(at);
    low ^= data.getInt64(at + 8);
    // Three products give the four words of the whole one. What a product has
    // above 64 bits is, reversed, below 64 in the product of what is reversed.
    final lowBits = _reversed(low), highBits = _reversed(high);
    final p0 = _product(low, f[0], f[1], f[2], f[3]);
    final p1 = _product(high, f[4], f[5], f[6], f[7]);
    final p2 = _product(low ^ high, f[8], f[9], f[10], f[11]) ^ p0 ^ p1;
    final q0 = _product(lowBits, f[12], f[13], f[14], f[15]);
    final q1 = _product(highBits, f[16], f[17], f[18], f[19]);
    final q2 =
        _product(lowBits ^ highBits, f[20], f[21], f[22], f[23]) ^ q0 ^ q1;
    var w0 = p0, w1 = _reversed(q0) >>> 1 ^ p2;
    var w2 = p1 ^ _reversed(q2) >>> 1, w3 = _reversed(q1) >>> 1;
    // The bits of both factors are reversed, so the product is one bit short.
    w3 = w3 << 1 | w2 >>> 63;
    w2 = w2 << 1 | w1 >>> 63;
    w1 = w1 << 1 | w0 >>> 63;
    w0 <<= 1;
    // The two low words are the high coefficients, which the polynomial
    // replaces.
    w1 ^= w0 << 63 ^ w0 << 62 ^ w0 << 57;
    w2 ^= w0 ^ w0 >>> 1 ^ w0 >>> 2 ^ w0 >>> 7;
    w2 ^= w1 << 63 ^ w1 << 62 ^ w1 << 57;
    w3 ^= w1 ^ w1 >>> 1 ^ w1 >>> 2 ^ w1 >>> 7;
    low = w2;
    high = w3;
  }
  sum
    ..[0] = low
    ..[1] = high;
}

const _every4th = 0x1111111111111111;

/// The low 64 bits of the product, without carries, of [x] and the word whose
/// every fourth bit from bit `i` is in `yi`.
///
/// Among such bits, a sum in an ordinary product is at most 16, whose carries
/// stay in the three bits that are dropped, or leave the word.
int _product(int x, int y0, int y1, int y2, int y3) {
  final x0 = x & _every4th, x1 = x & _every4th << 1;
  final x2 = x & _every4th << 2, x3 = x & _every4th << 3;
  final z0 = x0 * y0 ^ x1 * y3 ^ x2 * y2 ^ x3 * y1;
  final z1 = x0 * y1 ^ x1 * y0 ^ x2 * y3 ^ x3 * y2;
  final z2 = x0 * y2 ^ x1 * y1 ^ x2 * y0 ^ x3 * y3;
  final z3 = x0 * y3 ^ x1 * y2 ^ x2 * y1 ^ x3 * y0;
  return z0 & _every4th |
      z1 & _every4th << 1 |
      z2 & _every4th << 2 |
      z3 & _every4th << 3;
}

/// The bits of [x] from the lowest to the highest.
int _reversed(int x) {
  x = x >>> 1 & 0x5555555555555555 | (x & 0x5555555555555555) << 1;
  x = x >>> 2 & 0x3333333333333333 | (x & 0x3333333333333333) << 2;
  x = x >>> 4 & 0x0f0f0f0f0f0f0f0f | (x & 0x0f0f0f0f0f0f0f0f) << 4;
  x = x >>> 8 & 0x00ff00ff00ff00ff | (x & 0x00ff00ff00ff00ff) << 8;
  x = x >>> 16 & 0x0000ffff0000ffff | (x & 0x0000ffff0000ffff) << 16;
  return x >>> 32 | x << 32;
}
