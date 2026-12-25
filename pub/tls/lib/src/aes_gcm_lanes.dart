/// AES-GCM for a processor with instructions for it.
library;

import 'dart:typed_data';

import 'aes_gcm.dart';
import 'cipher_instructions.dart';

final class AesGcmOfLanes(Uint8List key) extends AesGcm {
  this : super.alone();

  /// The key of each round, after one that is added before the first.
  final _keys = _schedule(key);

  /// What multiplies the sum of the tag, as [_hash] wants it.
  late final _powers = _powersOf(_keys);

  @override
  Uint8List apply(
    Uint8List nonce,
    Uint8List additional,
    Uint8List buffer,
    int length, {
    required bool opens,
  }) {
    final first = Uint8List(16)..setAll(0, nonce);
    final counter = reversedBytes(Int32x4List.sublistView(first)[0]);
    final sum = Int32x4List(1);
    final aside = Uint8List(additional.length + 15 & -16)
      ..setAll(0, additional);
    _hash(_powers, sum, Int32x4List.sublistView(aside), 0, aside.length >> 4);
    final blocks = Int32x4List.sublistView(buffer), end = length + 15 >> 4;
    // Hashing what was just written, or is about to be read, finds it nearby.
    for (var at = 0; at < end; at += _nearby) {
      final next = at + _nearby < end ? at + _nearby : end;
      if (opens) _hash(_powers, sum, blocks, at, next);
      // The first block hides the tag, and the text starts with the second.
      _encrypt(_keys, counter + Int32x4(at + 2, 0, 0, 0), blocks, at, next);
      if (next == end) buffer.fillRange(length, 16 * end, 0);
      if (!opens) _hash(_powers, sum, blocks, at, next);
    }
    final lengths = Int32x4List(1);
    ByteData.sublistView(lengths)
      ..setUint64(0, 8 * additional.length)
      ..setUint64(8, 8 * length);
    _hash(_powers, sum, lengths, 0, 1);
    final tag = Int32x4List(1)..[0] = reversedBytes(sum[0]);
    _encrypt(_keys, counter + Int32x4(1, 0, 0, 0), tag, 0, 1);
    sum[0] = Int32x4(0, 0, 0, 0);
    return Uint8List.sublistView(tag);
  }

  @override
  void erase() {
    _keys.fillRange(0, _keys.length, Int32x4(0, 0, 0, 0));
    _powers.fillRange(0, _powers.length, Int32x4(0, 0, 0, 0));
  }
}

/// How many blocks are hidden before they are hashed.
const _nearby = 32;

/// How many blocks go through the instructions together. Each takes several
/// cycles, and can start in every one of these.
const _together = 8;

/// The keys of the rounds for [key].
Int32x4List _schedule(Uint8List key) {
  final given = AesGcm.wordsIn(key), rounds = given + 6;
  final keys = Int32x4List(rounds + 1), words = Uint32List.sublistView(keys);
  Uint8List.sublistView(keys).setAll(0, key);
  var constant = 1;
  for (var i = given; i < words.length; i++) {
    var word = words[i - 1];
    final first = i & given - 1 == 0;
    if (first || i & 7 == 4 && given == 8) {
      // Turning the rows changes nothing where all columns are the same.
      final columns = Int32x4(word, word, word, word);
      word = lastCipherRound(columns, Int32x4(0, 0, 0, 0)).x;
      if (first) {
        word = word >>> 8 & 0xffffff ^ word << 24 ^ constant;
        constant = constant << 1 ^ (constant >> 7) * 0x11b;
      }
    }
    words[i] = words[i - given] ^ word;
  }
  return keys;
}

/// Combines the [blocks] from [start] to [end] with the encrypted blocks from
/// [counter] on. That has its bytes from the last to the first, so that the
/// first lane counts.
void _encrypt(
  Int32x4List keys,
  Int32x4 counter,
  Int32x4List blocks,
  int start,
  int end,
) {
  final one = Int32x4(1, 0, 0, 0), last = keys.length - 1;
  final before = keys[last - 1], after = keys[last];
  var count = counter, at = start;
  for (; at + _together <= end; at += _together) {
    var b0 = reversedBytes(count);
    count += one;
    var b1 = reversedBytes(count);
    count += one;
    var b2 = reversedBytes(count);
    count += one;
    var b3 = reversedBytes(count);
    count += one;
    var b4 = reversedBytes(count);
    count += one;
    var b5 = reversedBytes(count);
    count += one;
    var b6 = reversedBytes(count);
    count += one;
    var b7 = reversedBytes(count);
    count += one;
    for (var i = 0; i < last - 1; i++) {
      final key = keys[i];
      b0 = cipherRound(b0, key);
      b1 = cipherRound(b1, key);
      b2 = cipherRound(b2, key);
      b3 = cipherRound(b3, key);
      b4 = cipherRound(b4, key);
      b5 = cipherRound(b5, key);
      b6 = cipherRound(b6, key);
      b7 = cipherRound(b7, key);
    }
    blocks[at] ^= lastCipherRound(b0, before) ^ after;
    blocks[at + 1] ^= lastCipherRound(b1, before) ^ after;
    blocks[at + 2] ^= lastCipherRound(b2, before) ^ after;
    blocks[at + 3] ^= lastCipherRound(b3, before) ^ after;
    blocks[at + 4] ^= lastCipherRound(b4, before) ^ after;
    blocks[at + 5] ^= lastCipherRound(b5, before) ^ after;
    blocks[at + 6] ^= lastCipherRound(b6, before) ^ after;
    blocks[at + 7] ^= lastCipherRound(b7, before) ^ after;
  }
  for (; at < end; at++) {
    var block = reversedBytes(count);
    count += one;
    for (var i = 0; i < last - 1; i++) {
      block = cipherRound(block, keys[i]);
    }
    blocks[at] ^= lastCipherRound(block, before) ^ after;
  }
}

// GHASH. A number is a polynomial modulo x^128 + x^7 + x^2 + x + 1. The first
// bit of a block is its lowest coefficient. With the bytes from the last to the
// first that is the highest bit of all, so a product of two such numbers is one
// bit short. The factors make up for it: they are multiplied by x before.
// Gueron and Kounavis describe this in
// https://www.intel.com/content/dam/develop/external/us/en/documents/clmul-wp-rev-2-02-2014-04-20.pdf

/// The powers of the hash key H, which is the encrypted block of zeros, from the
/// one for the first of the blocks that go together to H itself. After them, for
/// each the sum of its halves.
Int32x4List _powersOf(Int32x4List keys) {
  final powers = Int32x4List(2 * _together);
  const own = _together - 1;
  _encrypt(keys, Int32x4(0, 0, 0, 0), powers, own, _together);
  powers[own] = reversedBytes(powers[own]);
  final words = Int64List.sublistView(powers, own, _together);
  final low = words[0], high = words[1], carry = high >> 63;
  words
    ..[0] = low << 1 ^ carry & 1
    ..[1] = high << 1 ^ low >>> 63 ^ carry & 0xc2 << 56;
  for (var i = own; i >= 0; i--) {
    if (i < own) {
      powers[i] = _product(powers[i + 1], powers[own], powers[own + _together]);
    }
    powers[i + _together] = _withOther(powers[i]);
  }
  return powers;
}

/// The sum of each half of [x] and the other one.
@pragma('vm:prefer-inline')
Int32x4 _withOther(Int32x4 x) => x ^ x.shuffle(Int32x4.zwxy);

/// The product of [x] and [y], of which [halves] has the sum of the halves.
@pragma('vm:prefer-inline')
Int32x4 _product(Int32x4 x, Int32x4 y, Int32x4 halves) => _reduced(
  lowProduct(x, y),
  lowProduct(_withOther(x), halves),
  highProduct(x, y),
);

/// The number whose low, high and, with both of these added, middle parts are
/// given. Two steps replace the low 128 bits, 64 at a time.
@pragma('vm:prefer-inline')
Int32x4 _reduced(Int32x4 low, Int32x4 middle, Int32x4 high) {
  final none = Int32x4(0, 0, 0, 0), polynomial = Int32x4(0, 0xc2 << 24, 0, 0);
  final both = middle ^ low ^ high;
  var rest = low ^ none.shuffleMix(both, Int32x4.xyxy);
  rest = rest.shuffle(Int32x4.zwxy) ^ lowProduct(rest, polynomial);
  rest = rest.shuffle(Int32x4.zwxy) ^ lowProduct(rest, polynomial);
  return high ^ both.shuffleMix(none, Int32x4.zwzw) ^ rest;
}

/// Adds each of the [blocks] from [start] to [end] to [sum], and multiplies it
/// by H.
void _hash(
  Int32x4List powers,
  Int32x4List sum,
  Int32x4List blocks,
  int start,
  int end,
) {
  var hash = sum[0], at = start;
  for (; at + _together <= end; at += _together) {
    var low = Int32x4(0, 0, 0, 0), middle = low, high = low;
    for (var i = 0; i < _together; i++) {
      final x = reversedBytes(blocks[at + i]) ^ hash, y = powers[i];
      low ^= lowProduct(x, y);
      high ^= highProduct(x, y);
      middle ^= lowProduct(_withOther(x), powers[i + _together]);
      // Only the first block takes the sum so far.
      hash = Int32x4(0, 0, 0, 0);
    }
    hash = _reduced(low, middle, high);
  }
  const own = _together - 1;
  for (; at < end; at++) {
    final x = reversedBytes(blocks[at]) ^ hash;
    hash = _product(x, powers[own], powers[own + _together]);
  }
  sum[0] = hash;
}
