/// The SHA-256 digest that names and identifies what dartc writes.
library;

import 'dart:typed_data';

/// The digest of [bytes].
Uint8List sha256(Uint8List bytes) => (Sha256()..add(bytes)).close();

/// Digits that tell [bytes] from others, as a [Fingerprint] does.
String fingerprintOf(Uint8List bytes) =>
    hexOf((Fingerprint()..add(bytes)).close());

/// Tells what it was given from anything else that no one made to have the
/// same 16 bytes. It takes a small part of the time of [Sha256].
final class Fingerprint() {
  /// How many bytes [close] gives.
  static const length = 16;

  int _a = 0, _b = -1;

  void number(int word) {
    var a = (_a ^ word) * 0x9e3779b97f4a7c15;
    var b = (_b ^ word) * 0x2545f4914f6cdd1d;
    a ^= a >>> 32;
    b ^= b >>> 29;
    _a = a;
    _b = b;
  }

  void add(Uint8List bytes) {
    final data = ByteData.sublistView(bytes), whole = bytes.length & ~7;
    number(bytes.length);
    for (var i = 0; i < whole; i += 8) {
      number(data.getUint64(i));
    }
    for (var i = whole; i < bytes.length; i++) {
      number(bytes[i]);
    }
  }

  void text(String value) {
    number(value.length);
    for (var i = 0; i < value.length; i++) {
      number(value.codeUnitAt(i));
    }
  }

  Uint8List close() => Uint8List.sublistView(
    ByteData(length)
      ..setUint64(0, _a)
      ..setUint64(8, _b),
  );
}

/// [bytes] as hexadecimal digits.
String hexOf(Uint8List bytes) =>
    [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')].join();

/// The digest of bytes that come in parts.
/// [FIPS 180-4](https://doi.org/10.6028/NIST.FIPS.180-4)
final class Sha256() {
  final _state = Uint32List.fromList(const [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, //
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ]);

  /// The 64 words that a block becomes, and what each round adds to its own.
  final _words = Uint32List(128)..setRange(64, 128, _constants);

  /// The start of a block, of which [_length] tells how much is known.
  final _block = Uint8List(_blockBytes);
  var _length = 0;

  static const _blockBytes = 64;

  void add(Uint8List bytes) {
    var start = 0;
    final used = _length % _blockBytes;
    _length += bytes.length;
    if (used > 0) {
      start = _blockBytes - used;
      if (bytes.length < start) {
        _block.setRange(used, used + bytes.length, bytes);
        return;
      }
      _block.setRange(used, _blockBytes, bytes);
      _digest(_block, 0, _blockBytes);
    }
    final end = bytes.length - (bytes.length - start) % _blockBytes;
    _digest(bytes, start, end);
    _block.setRange(0, bytes.length - end, bytes, end);
  }

  /// The digest of all bytes, after which there may be no more.
  Uint8List close() {
    final bits = _length * 8, used = _length % _blockBytes;
    // A one, zeros and the number of bits complete the last block.
    final rest = Uint8List((used < _blockBytes - 8 ? 1 : 2) * _blockBytes)
      ..setRange(0, used, _block)
      ..[used] = 0x80;
    ByteData.sublistView(rest).setUint64(rest.length - 8, bits);
    _digest(rest, 0, rest.length);
    final result = ByteData(4 * _state.length);
    for (final (i, word) in _state.indexed) {
      result.setUint32(4 * i, word);
    }
    return Uint8List.sublistView(result);
  }

  /// Takes the blocks of [bytes] from [start] to [end].
  void _digest(Uint8List bytes, int start, int end) {
    final data = ByteData.sublistView(bytes);
    final state = _state, words = _words;
    // Only the low half of a sum counts.
    for (var at = start; at < end; at += _blockBytes) {
      for (var i = 0; i < 16; i++) {
        words[i] = data.getUint32(at + 4 * i);
      }
      for (var i = 16; i < 64; i++) {
        final x = words[i - 15], y = words[i - 2];
        words[i] =
            words[i - 16] +
            words[i - 7] +
            (_turn(x, 7) ^ _turn(x, 18) ^ x >> 3) +
            (_turn(y, 17) ^ _turn(y, 19) ^ y >> 10);
      }
      var a = state[0], b = state[1], c = state[2], d = state[3];
      var e = state[4], f = state[5], g = state[6], h = state[7];
      for (var i = 0; i < 64; i++) {
        final first =
            h +
            (_turn(e, 6) ^ _turn(e, 11) ^ _turn(e, 25)) +
            (g ^ e & (f ^ g)) +
            words[i] +
            words[i + 64];
        h = g;
        g = f;
        f = e;
        e = d + first & _word;
        final second =
            (_turn(a, 2) ^ _turn(a, 13) ^ _turn(a, 22)) + (a & b | c & (a | b));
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

  /// A word of 32 bits turned to the right.
  static int _turn(int word, int bits) =>
      word >> bits | word << 32 - bits & _word;

  static const _word = 0xffffffff;
}

/// The first 32 bits after the point of the cube roots of the first 64 primes.
const _constants = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, //
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];
