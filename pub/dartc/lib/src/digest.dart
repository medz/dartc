import 'dart:typed_data';

/// The SHA-256 of [bytes] in hexadecimal digits.
///
/// [FIPS 180-4](https://doi.org/10.6028/NIST.FIPS.180-4), section 6.2. The
/// compiler has a faster one, but this package brings nothing else with it.
String sha256(Uint8List bytes) {
  // A one, zeros and the number of bits complete the last block.
  final length = (bytes.length + 9 + 63) ~/ 64 * 64;
  final data = ByteData.sublistView(
    Uint8List(length)
      ..setAll(0, bytes)
      ..[bytes.length] = 0x80,
  )..setUint64(length - 8, bytes.length * 8);
  final state = Uint32List.fromList(const [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, //
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ]);
  final words = Uint32List(64), round = Uint32List(8);
  for (var at = 0; at < length; at += 64) {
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
    round.setAll(0, state);
    for (var i = 0; i < 64; i++) {
      final [a, b, c, _, e, f, g, h] = round;
      final first =
          h +
          (_turn(e, 6) ^ _turn(e, 11) ^ _turn(e, 25)) +
          (g ^ e & (f ^ g)) +
          _constants[i] +
          words[i];
      final second =
          (_turn(a, 2) ^ _turn(a, 13) ^ _turn(a, 22)) + (a & b | c & (a | b));
      round
        ..setRange(1, 8, round)
        ..[0] = first + second
        ..[4] += first;
    }
    for (var i = 0; i < 8; i++) {
      state[i] += round[i];
    }
  }
  return [for (final word in state) word.toRadixString(16).padLeft(8, '0')]
      .join();
}

/// A word of 32 bits turned to the right.
int _turn(int word, int bits) => word >> bits | word << 32 - bits & 0xffffffff;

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
