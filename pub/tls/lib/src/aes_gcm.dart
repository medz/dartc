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
    final mask = ByteData(64);
    counter[3] = 1;
    _encrypt(_keys, counter, mask, 0, 64);
    final sum = Int64List(2);
    final aside = Uint8List(additional.length + 15 & -16)
      ..setAll(0, additional);
    _hash(_factors, sum, ByteData.sublistView(aside), 0, aside.length);
    final data = ByteData.sublistView(buffer);
    counter[3] = 2;
    final whole = length & -64;
    _apply(_keys, _factors, counter, sum, data, whole, opens: opens);
    final end = length + 15 & -16;
    if (opens) _hash(_factors, sum, data, whole, end);
    if (whole < length) {
      _encrypt(_keys, counter, data, whole, whole + 64);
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

/// How many bytes are encrypted before they are hashed, or hashed before they
/// are decrypted. So many stay in the nearest cache.
const _stride = 1024;

/// Hides the text in the bytes of [data] below [end], a multiple of 64, or
/// shows it if [opens], and hashes what is hidden into [sum].
void _apply(
  Int64List keys,
  Int64List factors,
  Uint32List counter,
  Int64List sum,
  ByteData data,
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

/// The keys of the rounds for [key], two words each.
Int64List _schedule(Uint8List key) {
  if (key.length != 16 && key.length != 32) {
    throw ArgumentError('A key has 16 or 32 bytes.');
  }
  final given = key.length >> 2, rounds = given + 6;
  final words = Uint32List(4 * (rounds + 1));
  Uint8List.sublistView(words).setAll(0, key);
  // One round for a block of four equal columns substitutes the bytes of one.
  final none = Int64List(4), column = Uint32List(4), block = ByteData(64);
  int substituted(int word) {
    column.fillRange(0, 3, word);
    column[3] = _swapped(word);
    block.setInt32(0, 0);
    _encrypt(none, column, block, 0, 64);
    return block.getUint32(0, .little);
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
  final keys = Int64List(words.length >> 1);
  for (var i = 0; i < keys.length; i++) {
    keys[i] = words[2 * i] | words[2 * i + 1] << 32;
  }
  words.fillRange(0, words.length, 0);
  column.fillRange(0, 4, 0);
  block.buffer.asUint8List().fillRange(0, 64, 0);
  return keys;
}

/// Combines the bytes of [data] from [start] to [end] with the encrypted blocks
/// from [counter] on, whose last word counts them.
void _encrypt(
  Int64List keys,
  Uint32List counter,
  ByteData data,
  int start,
  int end,
) {
  final last = keys.length - 2;
  final first = counter[0] ^ counter[1] << 32 ^ keys[0];
  final second = counter[2] ^ keys[1];
  for (var at = start; at < end; at += 64) {
    final count = counter[3];
    counter[3] = count + 4;
    var a = first, c = first, e = first, g = first;
    var b = second ^ _swapped(count) << 32;
    var d = second ^ _swapped(count + 1) << 32;
    var f = second ^ _swapped(count + 2) << 32;
    var h = second ^ _swapped(count + 3) << 32;
    for (var i = 2; ; i += 2) {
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
      final low = keys[i], high = keys[i + 1];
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
    final low = keys[last], high = keys[last + 1];
    _add(data, at, a ^ low, b ^ high);
    _add(data, at + 16, c ^ low, d ^ high);
    _add(data, at + 32, e ^ low, f ^ high);
    _add(data, at + 48, g ^ low, h ^ high);
  }
}

/// Combines the block of [data] at [at] with the words [low] and [high].
@pragma('vm:prefer-inline')
void _add(ByteData data, int at, int low, int high) => data
  ..setInt64(at, data.getInt64(at, .little) ^ low, .little)
  ..setInt64(at + 8, data.getInt64(at + 8, .little) ^ high, .little);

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

/// Both words of the hash key H, which is the encrypted block of zeros, the low
/// one first, and then those of its square.
Int64List _factorsOf(Int64List keys) {
  final block = ByteData(64), factors = Int64List(4), square = Int64List(2);
  _encrypt(keys, Uint32List(4), block, 0, 64);
  factors[0] = block.getInt64(8);
  factors[1] = block.getInt64(0);
  _hash(factors, square, block, 0, 16);
  factors.setAll(2, square);
  block.buffer.asUint8List().fillRange(0, 64, 0);
  square.fillRange(0, 2, 0);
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
  final low = factors[0], high = factors[1];
  final pairs = start + (end - start & -32);
  // Of two blocks, the first is multiplied by H twice.
  _addBlocks(factors[2], factors[3], low, high, sum, data, start, pairs, 32);
  _addBlocks(low, high, 0, 0, sum, data, pairs, end, 16);
}

/// Adds [step] bytes of [data] at a time, which are one block or two, to [sum],
/// and multiplies the first by [f1] and [f0] and the second by [g1] and [g0].
void _addBlocks(
  int f0,
  int f1,
  int g0,
  int g1,
  Int64List sum,
  ByteData data,
  int start,
  int end,
  int step,
) {
  var low = sum[0], high = sum[1];
  for (var at = start; at < end; at += step) {
    high ^= data.getInt64(at);
    low ^= data.getInt64(at + 8);
    var nextLow = 0, nextHigh = 0;
    if (step == 32) {
      nextHigh = data.getInt64(at + 16);
      nextLow = data.getInt64(at + 24);
    }
    // Three products give the four words of the whole one. What a product has
    // above 64 bits is, reversed, below 64 in the product of what is reversed.
    final a = _reversed(low), b = _reversed(high);
    final c = _reversed(nextLow), d = _reversed(nextHigh);
    final f2 = _reversed(f0), f3 = _reversed(f1);
    final g2 = _reversed(g0), g3 = _reversed(g1);
    final p0 = _products(low, f0, nextLow, g0);
    final p1 = _products(high, f1, nextHigh, g1);
    final p2 =
        _products(low ^ high, f0 ^ f1, nextLow ^ nextHigh, g0 ^ g1) ^ p0 ^ p1;
    final q0 = _products(a, f2, c, g2);
    final q1 = _products(b, f3, d, g3);
    final q2 = _products(a ^ b, f2 ^ f3, c ^ d, g2 ^ g3) ^ q0 ^ q1;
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
  x = x >>> 8 & 0x00ff00ff00ff00ff | (x & 0x00ff00ff00ff00ff) << 8;
  x = x >>> 16 & 0x0000ffff0000ffff | (x & 0x0000ffff0000ffff) << 16;
  return x >>> 32 | x << 32;
}
