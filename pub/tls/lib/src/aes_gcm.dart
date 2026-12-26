/// The cipher AES-GCM of
/// [NIST SP 800-38D](https://doi.org/10.6028/NIST.SP.800-38D), with keys of 128
/// and 256 bits.
///
/// Tables would show the key in the caches. Here every bit is computed. dartc
/// finds the rounds of the cipher and the products in that, and uses what the
/// processor has for them.
library;

import 'dart:typed_data';

import 'aead.dart';

final class AesGcm(Uint8List key) extends Aead {
  /// The keys of the rounds, as [_encrypt] wants them.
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
    final mask = Int32x4List(4);
    counter[3] = 1;
    _encrypt(_keys, counter, mask, 0, 4);
    final sum = Int64List(2);
    final aside = Int32x4List(additional.length + 15 >> 4);
    Uint8List.sublistView(aside).setAll(0, additional);
    _hash(_factors, sum, aside, 0, aside.length);
    final data = Int32x4List.sublistView(buffer);
    counter[3] = 2;
    final whole = length >> 6 << 2;
    _apply(_keys, _factors, counter, sum, data, whole, opens: opens);
    // The last blocks go together with the one for both lengths.
    final rest = (length + 15 >> 4) - whole, last = Int32x4List(rest + 1);
    if (opens) last.setRange(0, rest, data, whole);
    if (rest > 0) {
      _encrypt(_keys, counter, data, whole, whole + 4);
      buffer.fillRange(length, 16 * whole + 64, 0);
    }
    if (!opens) last.setRange(0, rest, data, whole);
    ByteData.sublistView(last, rest)
      ..setUint64(0, 8 * additional.length)
      ..setUint64(8, 8 * length);
    _hash(_factors, sum, last, 0, rest + 1);
    final tag = Uint8List(Aead.tagBytes);
    ByteData.sublistView(tag)
      ..setInt64(0, sum[0])
      ..setInt64(8, sum[1]);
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
    _keys.fillRange(0, _keys.length, Int32x4.splat(0));
    _factors.fillRange(0, _factors.length, 0);
  }
}

/// How many blocks are encrypted before they are hashed, or hashed before they
/// are decrypted. So many stay in the nearest cache.
const _stride = 64;

/// Hides the text in the blocks of [data] below [end], a multiple of four, or
/// shows it if [opens], and hashes what is hidden into [sum].
void _apply(
  Int32x4List keys,
  Int64List factors,
  Uint32List counter,
  Int64List sum,
  Int32x4List data,
  int end, {
  required bool opens,
}) {
  for (var at = 0; at < end; at += _stride) {
    final next = at + _stride < end ? at + _stride : end;
    if (opens) _hash(factors, sum, data, at, next);
    _encrypt(keys, counter, data, at, next);
    if (!opens) _hash(factors, sum, data, at, next);
  }
}

// AES, for four blocks at once. Between the rounds, their bytes are in eight
// words in the order of the text, and so are the keys of the rounds. Within a
// round, word `i` has bit `i` of each byte.

/// The keys of the rounds for [key].
Int32x4List _schedule(Uint8List key) {
  if (key.length != 16 && key.length != 32) {
    throw ArgumentError('A key has 16 or 32 bytes.');
  }
  final given = key.length >> 2, rounds = given + 6;
  final keys = Int32x4List(rounds + 1), words = Uint32List.sublistView(keys);
  Uint8List.sublistView(words).setAll(0, key);
  // One round for a block of four equal columns substitutes the bytes of one.
  final none = Int32x4List(2), column = Uint32List(4), block = Int32x4List(4);
  int substituted(int word) {
    column.fillRange(0, 3, word);
    column[3] = _swapped(word);
    block[0] = Int32x4.splat(0);
    _encrypt(none, column, block, 0, 4);
    return block[0].x & 0xffffffff;
  }

  var constant = 1;
  for (var i = given; i < words.length; i++) {
    var word = words[i - 1];
    if (i & given - 1 == 0) {
      word = substituted(word);
      word = word >>> 8 ^ word << 24 ^ constant;
      constant = constant << 1 ^ (constant >> 7) * 0x11b;
    } else if (i & 7 == 4 && given == 8) {
      word = substituted(word);
    }
    words[i] = words[i - given] ^ word;
  }
  column.fillRange(0, 4, 0);
  block.fillRange(0, 4, Int32x4.splat(0));
  return keys;
}

/// Combines the blocks of [data] from [start] to [end] with the encrypted blocks
/// from [counter] on, whose last word counts them.
void _encrypt(
  Int32x4List keys,
  Uint32List counter,
  Int32x4List data,
  int start,
  int end,
) {
  final last = keys.length - 1;
  final first = counter[0] ^ counter[1] << 32 ^ _first(keys[0]);
  final second = counter[2] ^ _second(keys[0]);
  for (var at = start; at < end; at += 4) {
    final count = counter[3];
    counter[3] = count + 4;
    var a = first, c = first, e = first, g = first;
    var b = second ^ _swapped(count) << 32;
    var d = second ^ _swapped(count + 1) << 32;
    var f = second ^ _swapped(count + 2) << 32;
    var h = second ^ _swapped(count + 3) << 32;
    for (var i = 1; ; i++) {
      (a, b, c, d, e, f, g, h) = _exchange(a, b, c, d, e, f, g, h, 1, _bits);
      (a, c, b, d, e, g, f, h) = _exchange(a, c, b, d, e, g, f, h, 2, _pairs);
      (a, e, b, f, c, g, d, h) = _exchange(a, e, b, f, c, g, d, h, 4, _halves);
      (a, b, c, d, e, f, g, h) = _substitute(a, b, c, d, e, f, g, h);
      a = _turnRows(a);
      b = _turnRows(b);
      c = _turnRows(c);
      d = _turnRows(d);
      e = _turnRows(e);
      f = _turnRows(f);
      g = _turnRows(g);
      h = _turnRows(h);
      if (i == last) break;
      (a, b, c, d, e, f, g, h) = _mixColumns(a, b, c, d, e, f, g, h);
      (a, b, c, d, e, f, g, h) = _exchange(a, b, c, d, e, f, g, h, 1, _bits);
      (a, c, b, d, e, g, f, h) = _exchange(a, c, b, d, e, g, f, h, 2, _pairs);
      (a, e, b, f, c, g, d, h) = _exchange(a, e, b, f, c, g, d, h, 4, _halves);
      final low = _first(keys[i]), high = _second(keys[i]);
      a ^= low;
      b ^= high;
      c ^= low;
      d ^= high;
      e ^= low;
      f ^= high;
      g ^= low;
      h ^= high;
    }
    (a, b, c, d, e, f, g, h) = _exchange(a, b, c, d, e, f, g, h, 1, _bits);
    (a, c, b, d, e, g, f, h) = _exchange(a, c, b, d, e, g, f, h, 2, _pairs);
    (a, e, b, f, c, g, d, h) = _exchange(a, e, b, f, c, g, d, h, 4, _halves);
    final low = _first(keys[last]), high = _second(keys[last]);
    data
      ..[at] ^= _joined(a ^ low, b ^ high)
      ..[at + 1] ^= _joined(c ^ low, d ^ high)
      ..[at + 2] ^= _joined(e ^ low, f ^ high)
      ..[at + 3] ^= _joined(g ^ low, h ^ high);
  }
}

/// The first eight bytes of [block], the first one lowest.
@pragma('vm:prefer-inline')
int _first(Int32x4 block) => block.x & 0xffffffff | block.y << 32;

/// The other eight bytes of [block].
@pragma('vm:prefer-inline')
int _second(Int32x4 block) => block.z & 0xffffffff | block.w << 32;

/// The block with the bytes of [first] and then those of [second].
@pragma('vm:prefer-inline')
Int32x4 _joined(int first, int second) =>
    Int32x4(first, first >> 32, second, second >> 32);

/// The low four bytes of [x] in the other order.
@pragma('vm:prefer-inline')
int _swapped(int x) =>
    x >>> 24 & 0xff | x >>> 8 & 0xff00 | (x & 0xff00) << 8 | (x & 0xff) << 24;

// Three exchanges with these put bit `j` of each byte of word `i` where bit `i`
// of that byte of word `j` was.
const _bits = 0x5555555555555555, _pairs = 0x3333333333333333;
const _halves = 0x0f0f0f0f0f0f0f0f;

typedef _Words = (int, int, int, int, int, int, int, int);

/// Exchanges the bits of the first word of each pair that are [by] above those
/// in [mask] with the bits of the second there.
@pragma('vm:prefer-inline')
_Words _exchange(
  int a,
  int b,
  int c,
  int d,
  int e,
  int f,
  int g,
  int h,
  int by,
  int mask,
) {
  final i = (a >>> by ^ b) & mask, j = (c >>> by ^ d) & mask;
  final k = (e >>> by ^ f) & mask, l = (g >>> by ^ h) & mask;
  return (
    a ^ i << by,
    b ^ i,
    c ^ j << by,
    d ^ j,
    e ^ k << by,
    f ^ k,
    g ^ l << by,
    h ^ l,
  );
}

/// Substitutes the bytes whose bits are in the words, from the lowest to the
/// highest.
///
/// This is the circuit of Boyar and Peralta,
/// https://eprint.iacr.org/2009/191.
@pragma('vm:prefer-inline')
_Words _substitute(
  int x7,
  int x6,
  int x5,
  int x4,
  int x3,
  int x2,
  int x1,
  int x0,
) {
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
  return (
    ~(t48 ^ t60),
    ~(z12 ^ t48 ^ t62),
    t37 & y3 ^ t33 & y4 ^ t65,
    z2 ^ z5 ^ t66,
    s3,
    ~(z16 ^ t41 & y8 ^ t64 ^ t65),
    ~(t64 ^ s3),
    t59 ^ t63,
  );
}

/// Turns row `i` of each block left by `i` columns. Byte `i` of a word has two
/// columns of row `i & 3` for each block, the first two in its even bits.
@pragma('vm:prefer-inline')
int _turnRows(int x) {
  final halves = (x ^ x >>> 32) & 0xff00ff00;
  x ^= halves ^ halves << 32;
  final columns = (x ^ x >>> 1) & 0x0055550055550000;
  return x ^ columns ^ columns << 1;
}

/// Multiplies each column by the polynomial of the cipher.
@pragma('vm:prefer-inline')
_Words _mixColumns(int a, int b, int c, int d, int e, int f, int g, int h) {
  final i = _withNextRow(a), j = _withNextRow(b), k = _withNextRow(c);
  final l = _withNextRow(d), m = _withNextRow(e), n = _withNextRow(f);
  final o = _withNextRow(g), p = _withNextRow(h);
  return (
    a ^ p ^ _twice(i),
    b ^ i ^ p ^ _twice(j),
    c ^ j ^ _twice(k),
    d ^ k ^ p ^ _twice(l),
    e ^ l ^ p ^ _twice(m),
    f ^ m ^ _twice(n),
    g ^ n ^ _twice(o),
    h ^ o ^ _twice(p),
  );
}

/// The sum of each row of [x] and the next one.
@pragma('vm:prefer-inline')
int _withNextRow(int x) =>
    x ^ (x >>> 8 & 0x00ffffff00ffffff) ^ (x & 0x000000ff000000ff) << 24;

/// The sum of each row of [x] and the one after the next.
@pragma('vm:prefer-inline')
int _twice(int x) =>
    x ^ (x >>> 16 & 0x0000ffff0000ffff) ^ (x & 0x0000ffff0000ffff) << 16;

// GHASH. A number is a polynomial modulo x^128 + x^7 + x^2 + x + 1. The first
// bit of a block is its lowest coefficient, and the highest bit of its word.

/// The powers of the hash key H, which is the encrypted block of zeros, from the
/// fourth down to H. Each has two words, the high one first, as a block does.
Int64List _factorsOf(Int32x4List keys) {
  final block = Int32x4List(4), factors = Int64List(8), power = Int64List(2);
  _encrypt(keys, Uint32List(4), block, 0, 4);
  power[0] = _backward(_first(block[0]));
  power[1] = _backward(_second(block[0]));
  factors.setAll(6, power);
  block.fillRange(0, 4, Int32x4.splat(0));
  // A block of zeros leaves the power, and multiplies it by H.
  for (var at = 4; at >= 0; at -= 2) {
    _hash(factors, power, block, 0, 1);
    factors.setAll(at, power);
  }
  power.fillRange(0, 2, 0);
  return factors;
}

/// Adds each block of [data] from [start] to [end] to [sum], and multiplies it
/// by H.
void _hash(
  Int64List factors,
  Int64List sum,
  Int32x4List data,
  int start,
  int end,
) {
  final rest = end - start & 3;
  if (rest > 0) {
    // Blocks of zeros before the first one that is added to a sum that is zero
    // change nothing.
    final last = Int32x4List(4)..setRange(4 - rest, 4, data, start);
    last[4 - rest] ^= _joined(_backward(sum[0]), _backward(sum[1]));
    sum.fillRange(0, 2, 0);
    _addBlocks(factors, sum, last, 0, 4);
  }
  _addBlocks(factors, sum, data, start + rest, end);
}

/// Adds four blocks of [data] at a time to [sum], and multiplies the first by
/// the fourth power of H and the last by H.
///
/// Three products give the four words of a whole one. What a product has above
/// 64 bits is, reversed, below 64 in the product of what is reversed.
void _addBlocks(
  Int64List factors,
  Int64List sum,
  Int32x4List data,
  int start,
  int end,
) {
  final f0 = factors[0], f1 = factors[1], f2 = factors[2], f3 = factors[3];
  final f4 = factors[4], f5 = factors[5], f6 = factors[6], f7 = factors[7];
  final g0 = _reversed(f0), g1 = _reversed(f1), g2 = _reversed(f2);
  final g3 = _reversed(f3), g4 = _reversed(f4), g5 = _reversed(f5);
  final g6 = _reversed(f6), g7 = _reversed(f7);
  var high = sum[0], low = sum[1];
  for (var at = start; at < end; at += 4) {
    final d0 = data[at], d1 = data[at + 1];
    final d2 = data[at + 2], d3 = data[at + 3];
    final a0 = high ^ _backward(_first(d0)), a1 = low ^ _backward(_second(d0));
    final a2 = _backward(_first(d1)), a3 = _backward(_second(d1));
    final a4 = _backward(_first(d2)), a5 = _backward(_second(d2));
    final a6 = _backward(_first(d3)), a7 = _backward(_second(d3));
    final b0 = _reversed(a0), b1 = _reversed(a1), b2 = _reversed(a2);
    final b3 = _reversed(a3), b4 = _reversed(a4), b5 = _reversed(a5);
    final b6 = _reversed(a6), b7 = _reversed(a7);
    final p0 = _products(a1, f1, a3, f3) ^ _products(a5, f5, a7, f7);
    final p1 = _products(a0, f0, a2, f2) ^ _products(a4, f4, a6, f6);
    final p2 =
        _products(a0 ^ a1, f0 ^ f1, a2 ^ a3, f2 ^ f3) ^
        _products(a4 ^ a5, f4 ^ f5, a6 ^ a7, f6 ^ f7);
    final q0 = _products(b1, g1, b3, g3) ^ _products(b5, g5, b7, g7);
    final q1 = _products(b0, g0, b2, g2) ^ _products(b4, g4, b6, g6);
    final q2 =
        _products(b0 ^ b1, g0 ^ g1, b2 ^ b3, g2 ^ g3) ^
        _products(b4 ^ b5, g4 ^ g5, b6 ^ b7, g6 ^ g7);
    var w0 = p0, w1 = _reversed(q0) >>> 1 ^ p2 ^ p0 ^ p1;
    var w2 = p1 ^ _reversed(q2 ^ q0 ^ q1) >>> 1, w3 = _reversed(q1) >>> 1;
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
    ..[0] = high
    ..[1] = low;
}

const _every4th = 0x1111111111111111;

/// The low 64 bits of the sum of two products, without carries, of [x] and [y]
/// and of [u] and [v].
///
/// Among every fourth bit of both, a sum in an ordinary product is at most 16,
/// whose carries stay in the three bits that are dropped, or leave the word.
int _products(int x, int y, int u, int v) {
  final x0 = x & _every4th, x1 = x & _every4th << 1;
  final x2 = x & _every4th << 2, x3 = x & _every4th << 3;
  final y0 = y & _every4th, y1 = y & _every4th << 1;
  final y2 = y & _every4th << 2, y3 = y & _every4th << 3;
  final u0 = u & _every4th, u1 = u & _every4th << 1;
  final u2 = u & _every4th << 2, u3 = u & _every4th << 3;
  final v0 = v & _every4th, v1 = v & _every4th << 1;
  final v2 = v & _every4th << 2, v3 = v & _every4th << 3;
  final z0 = x0 * y0 ^ x1 * y3 ^ x2 * y2 ^ x3 * y1;
  final z1 = x0 * y1 ^ x1 * y0 ^ x2 * y3 ^ x3 * y2;
  final z2 = x0 * y2 ^ x1 * y1 ^ x2 * y0 ^ x3 * y3;
  final z3 = x0 * y3 ^ x1 * y2 ^ x2 * y1 ^ x3 * y0;
  final w0 = u0 * v0 ^ u1 * v3 ^ u2 * v2 ^ u3 * v1;
  final w1 = u0 * v1 ^ u1 * v0 ^ u2 * v3 ^ u3 * v2;
  final w2 = u0 * v2 ^ u1 * v1 ^ u2 * v0 ^ u3 * v3;
  final w3 = u0 * v3 ^ u1 * v2 ^ u2 * v1 ^ u3 * v0;
  return (z0 ^ w0) & _every4th |
      (z1 ^ w1) & _every4th << 1 |
      (z2 ^ w2) & _every4th << 2 |
      (z3 ^ w3) & _every4th << 3;
}

/// The bits of [x] from the lowest to the highest.
int _reversed(int x) {
  x = x >>> 1 & 0x5555555555555555 | (x & 0x5555555555555555) << 1;
  x = x >>> 2 & 0x3333333333333333 | (x & 0x3333333333333333) << 2;
  x = x >>> 4 & 0x0f0f0f0f0f0f0f0f | (x & 0x0f0f0f0f0f0f0f0f) << 4;
  return _backward(x);
}

/// The bytes of [x] in the other order.
int _backward(int x) {
  x = x >>> 8 & 0x00ff00ff00ff00ff | (x & 0x00ff00ff00ff00ff) << 8;
  x = x >>> 16 & 0x0000ffff0000ffff | (x & 0x0000ffff0000ffff) << 16;
  return x >>> 32 | x << 32;
}
