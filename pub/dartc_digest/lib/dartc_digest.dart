/// The SHA-256 digest that names and identifies what dartc writes.
library;

import 'dart:typed_data';

/// The digest of [bytes].
Uint8List sha256(Uint8List bytes) => (Sha256()..add(bytes)).close();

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
  final _schedule = Uint32List(64);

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
    final data = ByteData.sublistView(bytes, start, end);
    final state = _state, schedule = _schedule, constants = _constants;
    // Two copies of a word side by side turn with one shift.
    for (var at = 0; at < data.lengthInBytes; at += _blockBytes) {
      for (var i = 0; i < 16; i++) {
        schedule[i] = data.getUint32(at + 4 * i);
      }
      for (var i = 16; i < 64; i++) {
        final x = schedule[i - 15], y = schedule[i - 2];
        final xx = x | x << 32, yy = y | y << 32;
        schedule[i] =
            schedule[i - 16] +
            schedule[i - 7] +
            ((xx >> 7 ^ xx >> 18) & _word ^ x >> 3) +
            ((yy >> 17 ^ yy >> 19) & _word ^ y >> 10);
      }
      var a = state[0], b = state[1], c = state[2], d = state[3];
      var e = state[4], f = state[5], g = state[6], h = state[7];
      for (var i = 0; i < 64; i++) {
        final aa = a | a << 32, ee = e | e << 32;
        final first =
            h +
            ((ee >> 6 ^ ee >> 11 ^ ee >> 25) & _word) +
            (g ^ e & (f ^ g)) +
            constants[i] +
            schedule[i];
        final second =
            ((aa >> 2 ^ aa >> 13 ^ aa >> 22) & _word) + (a & b | c & (a | b));
        h = g;
        g = f;
        f = e;
        e = d + first & _word;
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

  static const _word = 0xffffffff;
}

/// The first 32 bits after the point of the cube roots of the first 64 primes.
final _constants = Uint32List.fromList(const [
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
]);
