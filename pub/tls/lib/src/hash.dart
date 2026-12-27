/// The hash functions of [FIPS 180-4](https://doi.org/10.6028/NIST.FIPS.180-4).
library;

import 'dart:typed_data';

import 'wipe.dart';

/// A hash function whose input comes in parts.
sealed class Hash(
  /// The bytes of a digest.
  final int digestBytes,

  /// The bytes that are hashed at once, a power of two.
  final int blockBytes,
) {
  /// The start of a block, of which [_length] tells how much is known.
  final _block = Uint8List(blockBytes);
  var _length = 0;

  /// What the blocks so far became, and room for the words of the next one.
  TypedDataList<int> get _state;
  TypedDataList<int> get _words;

  /// A hash without input.
  Hash _fresh();

  /// Takes the blocks of [data] from [start] to [end].
  void _take(ByteData data, int start, int end);

  /// Writes [_state] to [data].
  void _write(ByteData data);

  void add(Uint8List bytes) {
    final used = _length & blockBytes - 1;
    var start = 0;
    _length += bytes.length;
    if (used > 0) {
      start = blockBytes - used;
      if (bytes.length < start) {
        _block.setRange(used, used + bytes.length, bytes);
        return;
      }
      _block.setRange(used, blockBytes, bytes);
      _take(ByteData.sublistView(_block), 0, blockBytes);
    }
    final end = bytes.length - (bytes.length - start & blockBytes - 1);
    if (start < end) _take(ByteData.sublistView(bytes), start, end);
    _block.setRange(0, bytes.length - end, bytes, end);
  }

  /// The digest of the whole input, after which there may be no more.
  Uint8List close() {
    // A one, zeros and the number of bits complete the last block. That number
    // takes an eighth of a block.
    final data = ByteData.sublistView(_block);
    var used = _length & blockBytes - 1;
    _block[used++] = 0x80;
    if (used > blockBytes - (blockBytes >> 3)) {
      _block.fillRange(used, blockBytes, 0);
      _take(data, 0, blockBytes);
      used = 0;
    }
    _block.fillRange(used, blockBytes, 0);
    data.setUint64(blockBytes - 8, _length * 8);
    _take(data, 0, blockBytes);
    _write(data);
    final digest = _block.sublist(0, digestBytes);
    clear();
    return digest;
  }

  /// A hash of the same input, to which each of the two can add its own.
  Hash copy() => _fresh()
    .._length = _length
    .._block.setAll(0, _block)
    .._state.setAll(0, _state);

  /// Overwrites what tells of the input, after which there may be no more.
  void clear() {
    _block.fillRange(0, blockBytes, 0);
    wipe(_state);
    wipe(_words);
  }
}

final class Sha256() extends Hash {
  @override
  final Uint32List _state = _upperHalves(_squareRoots, 8);

  @override
  final Uint32List _words = Uint32List(64);

  this : super(32, 64);

  @override
  Hash _fresh() => Sha256();

  @override
  void _take(ByteData data, int start, int end) =>
      _sha256(_state, _words, _constants256, data, start, end);

  @override
  void _write(ByteData data) {
    for (var i = 0; i < 8; i++) {
      data.setUint32(4 * i, _state[i]);
    }
  }
}

/// SHA-512, and SHA-384, which starts from other words and gives fewer.
final class Sha512._(int digestBytes, int start) extends Hash {
  @override
  final Int64List _state = Int64List.fromList([
    for (var i = start; i < start + 8; i++) _squareRoots[i],
  ]);

  @override
  final Int64List _words = Int64List(80);

  this : super(digestBytes, 128);

  new() : this._(64, 0);

  new sha384() : this._(48, 8);

  @override
  Hash _fresh() => Sha512._(digestBytes, 0);

  @override
  void _take(ByteData data, int start, int end) =>
      _sha512(_state, _words, _cubeRoots, data, start, end);

  @override
  void _write(ByteData data) {
    for (var i = 0; i < 8; i++) {
      data.setInt64(8 * i, _state[i]);
    }
  }
}

/// The hash function of files that a password protects, and of nothing that
/// others sign.
final class Sha1() extends Hash {
  @override
  final Uint32List _state = Uint32List.fromList(const [
    0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0, //
  ]);

  @override
  final Uint32List _words = Uint32List(80);

  this : super(20, 64);

  @override
  Hash _fresh() => Sha1();

  @override
  void _take(ByteData data, int start, int end) =>
      _sha1(_state, _words, data, start, end);

  @override
  void _write(ByteData data) {
    for (var i = 0; i < 5; i++) {
      data.setUint32(4 * i, _state[i]);
    }
  }
}

const _word = 0xffffffff;

/// [x], of 32 bits, turned right by [n].
@pragma('vm:prefer-inline')
int _turn32(int x, int n) => x >>> n | x << 32 - n & _word;

@pragma('vm:prefer-inline')
int _turn64(int x, int n) => x >>> n | x << 64 - n;

/// Hashes the blocks of [data] from [start] to [end] into [state] by SHA-256.
/// The words of a block become the 64 of [words], and round `i` adds
/// `constants[i]`.
void _sha256(
  Uint32List state,
  Uint32List words,
  Uint32List constants,
  ByteData data,
  int start,
  int end,
) {
  for (var at = start; at < end; at += 64) {
    for (var i = 0; i < 16; i++) {
      words[i] = data.getUint32(at + 4 * i);
    }
    for (var i = 16; i < 64; i++) {
      final x = words[i - 15], y = words[i - 2];
      words[i] =
          words[i - 16] +
          words[i - 7] +
          (_turn32(x, 7) ^ _turn32(x, 18) ^ x >>> 3) +
          (_turn32(y, 17) ^ _turn32(y, 19) ^ y >>> 10);
    }
    var a = state[0], b = state[1], c = state[2], d = state[3];
    var e = state[4], f = state[5], g = state[6], h = state[7];
    for (var i = 0; i < 64; i++) {
      final first =
          h +
          (_turn32(e, 6) ^ _turn32(e, 11) ^ _turn32(e, 25)) +
          (g ^ e & (f ^ g)) +
          words[i] +
          constants[i];
      h = g;
      g = f;
      f = e;
      e = d + first & _word;
      final second =
          (_turn32(a, 2) ^ _turn32(a, 13) ^ _turn32(a, 22)) +
          (a & b | c & (a | b));
      d = c;
      c = b;
      b = a;
      a = first + second & _word;
    }
    state
      ..[0] += a
      ..[1] += b
      ..[2] += c
      ..[3] += d
      ..[4] += e
      ..[5] += f
      ..[6] += g
      ..[7] += h;
  }
}

/// As [_sha256], by SHA-1.
void _sha1(
  Uint32List state,
  Uint32List words,
  ByteData data,
  int start,
  int end,
) {
  for (var at = start; at < end; at += 64) {
    for (var i = 0; i < 16; i++) {
      words[i] = data.getUint32(at + 4 * i);
    }
    for (var i = 16; i < 80; i++) {
      words[i] = _turn32(
        words[i - 3] ^ words[i - 8] ^ words[i - 14] ^ words[i - 16],
        31,
      );
    }
    var a = state[0], b = state[1], c = state[2], d = state[3], e = state[4];
    for (var i = 0; i < 80; i++) {
      final mix = i < 20
          ? (d ^ b & (c ^ d)) + 0x5a827999
          : i < 40
          ? (b ^ c ^ d) + 0x6ed9eba1
          : i < 60
          ? (b & c | d & (b | c)) + 0x8f1bbcdc
          : (b ^ c ^ d) + 0xca62c1d6;
      final next = _turn32(a, 27) + mix + e + words[i] & _word;
      e = d;
      d = c;
      c = _turn32(b, 2);
      b = a;
      a = next;
    }
    state
      ..[0] += a
      ..[1] += b
      ..[2] += c
      ..[3] += d
      ..[4] += e;
  }
}

/// As [_sha256], by SHA-512. Its words need all 64 bits, for which the official
/// `dart` may allocate an object. See `SECURITY.md`.
void _sha512(
  Int64List state,
  Int64List words,
  Int64List constants,
  ByteData data,
  int start,
  int end,
) {
  for (var at = start; at < end; at += 128) {
    for (var i = 0; i < 16; i++) {
      words[i] = data.getInt64(at + 8 * i);
    }
    for (var i = 16; i < 80; i++) {
      final x = words[i - 15], y = words[i - 2];
      words[i] =
          words[i - 16] +
          words[i - 7] +
          (_turn64(x, 1) ^ _turn64(x, 8) ^ x >>> 7) +
          (_turn64(y, 19) ^ _turn64(y, 61) ^ y >>> 6);
    }
    var a = state[0], b = state[1], c = state[2], d = state[3];
    var e = state[4], f = state[5], g = state[6], h = state[7];
    for (var i = 0; i < 80; i++) {
      final first =
          h +
          (_turn64(e, 14) ^ _turn64(e, 18) ^ _turn64(e, 41)) +
          (g ^ e & (f ^ g)) +
          words[i] +
          constants[i];
      h = g;
      g = f;
      f = e;
      e = d + first;
      final second =
          (_turn64(a, 28) ^ _turn64(a, 34) ^ _turn64(a, 39)) +
          (a & b | c & (a | b));
      d = c;
      c = b;
      b = a;
      a = first + second;
    }
    state
      ..[0] += a
      ..[1] += b
      ..[2] += c
      ..[3] += d
      ..[4] += e
      ..[5] += f
      ..[6] += g
      ..[7] += h;
  }
}

/// The upper halves of the first [length] words of [from]. SHA-256 takes 32
/// bits of the roots of which SHA-512 takes 64.
Uint32List _upperHalves(Int64List from, int length) {
  final halves = Uint32List(length);
  for (var i = 0; i < length; i++) {
    halves[i] = from[i] >>> 32;
  }
  return halves;
}

final _constants256 = _upperHalves(_cubeRoots, 64);

/// The first 64 bits after the point of the cube roots of the first 80 primes.
final _cubeRoots = Int64List.fromList(const [
  0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, //
  0xe9b5dba58189dbbc, 0x3956c25bf348b538, 0x59f111f1b605d019,
  0x923f82a4af194f9b, 0xab1c5ed5da6d8118, 0xd807aa98a3030242,
  0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
  0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235,
  0xc19bf174cf692694, 0xe49b69c19ef14ad2, 0xefbe4786384f25e3,
  0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65, 0x2de92c6f592b0275,
  0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
  0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f,
  0xbf597fc7beef0ee4, 0xc6e00bf33da88fc2, 0xd5a79147930aa725,
  0x06ca6351e003826f, 0x142929670a0e6e70, 0x27b70a8546d22ffc,
  0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
  0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6,
  0x92722c851482353b, 0xa2bfe8a14cf10364, 0xa81a664bbc423001,
  0xc24b8b70d0f89791, 0xc76c51a30654be30, 0xd192e819d6ef5218,
  0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
  0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99,
  0x34b0bcb5e19b48a8, 0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb,
  0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3, 0x748f82ee5defb2fc,
  0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
  0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915,
  0xc67178f2e372532b, 0xca273eceea26619c, 0xd186b8c721c0c207,
  0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178, 0x06f067aa72176fba,
  0x0a637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
  0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc,
  0x431d67c49c100d4c, 0x4cc5d4becb3e42b6, 0x597f299cfc657e2a,
  0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
]);

/// The first 64 bits after the point of the square roots of the first 16
/// primes.
final _squareRoots = Int64List.fromList(const [
  0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, //
  0xa54ff53a5f1d36f1, 0x510e527fade682d1, 0x9b05688c2b3e6c1f,
  0x1f83d9abfb41bd6b, 0x5be0cd19137e2179,
  0xcbbb9d5dc1059ed8, 0x629a292a367cd507, 0x9159015a3070dd17,
  0x152fecd8f70e5939, 0x67332667ffc00b31, 0x8eb44a8768581511,
  0xdb0c2e0d64f98fa7, 0x47b5481dbefa4fa4,
]);
