/// The two old digests that protocols still name. Neither is safe against
/// somebody who looks for two inputs with the same digest.
library;

import 'dart:typed_data';

/// [RFC 1321](https://www.rfc-editor.org/rfc/rfc1321)
Uint8List md5(List<int> data) {
  final words = _padded(data, Endian.little);
  final state = Uint32List.fromList(const [
    0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, //
  ]);
  for (var start = 0; start < words.length; start += 16) {
    var [a, b, c, d] = state;
    for (var i = 0; i < 64; i++) {
      final (mix, word) = switch (i >> 4) {
        0 => (b & c | ~b & d, i),
        1 => (d & b | ~d & c, 5 * i + 1),
        2 => (b ^ c ^ d, 3 * i + 5),
        _ => (c ^ (b | ~d & 0xffffffff), 7 * i),
      };
      final sum = a + mix + _sines[i] + words[start + (word & 15)] & 0xffffffff;
      final turned = _rotated(sum, _turns[i >> 4][i & 3]);
      (a, b, c, d) = (d, b + turned & 0xffffffff, b, c);
    }
    state
      ..[0] += a
      ..[1] += b
      ..[2] += c
      ..[3] += d;
  }
  return _bytesOf(state, Endian.little);
}

const _turns = [
  [7, 12, 17, 22],
  [5, 9, 14, 20],
  [4, 11, 16, 23],
  [6, 10, 15, 21],
];

/// The first 32 bits after the point of the sine of each number from 1 on.
const _sines = [
  0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, //
  0xa8304613, 0xfd469501, 0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be,
  0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821, 0xf61e2562, 0xc040b340,
  0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
  0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8,
  0x676f02d9, 0x8d2a4c8a, 0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c,
  0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70, 0x289b7ec6, 0xeaa127fa,
  0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
  0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92,
  0xffeff47d, 0x85845dd1, 0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1,
  0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
];

/// [RFC 3174](https://www.rfc-editor.org/rfc/rfc3174)
Uint8List sha1(List<int> data) {
  final words = _padded(data, Endian.big);
  final state = Uint32List.fromList(const [
    0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0, //
  ]);
  final schedule = Uint32List(80);
  for (var start = 0; start < words.length; start += 16) {
    schedule.setRange(0, 16, words, start);
    for (var i = 16; i < 80; i++) {
      schedule[i] = _rotated(
        schedule[i - 3] ^ schedule[i - 8] ^ schedule[i - 14] ^ schedule[i - 16],
        1,
      );
    }
    var [a, b, c, d, e] = state;
    for (var i = 0; i < 80; i++) {
      final mix = switch (i ~/ 20) {
        0 => (b & c | ~b & d) + 0x5a827999,
        1 => (b ^ c ^ d) + 0x6ed9eba1,
        2 => (b & c | b & d | c & d) + 0x8f1bbcdc,
        _ => (b ^ c ^ d) + 0xca62c1d6,
      };
      final sum = _rotated(a, 5) + mix + e + schedule[i] & 0xffffffff;
      (a, b, c, d, e) = (sum, a, _rotated(b, 30), c, d);
    }
    state
      ..[0] += a
      ..[1] += b
      ..[2] += c
      ..[3] += d
      ..[4] += e;
  }
  return _bytesOf(state, Endian.big);
}

int _rotated(int word, int count) =>
    (word << count | word >> 32 - count) & 0xffffffff;

/// [data], a one, zeros and the number of bits, as words of 32 bits.
Uint32List _padded(List<int> data, Endian order) {
  final length = data.length;
  final size = (length + 9 + 63) & ~63;
  final bytes = Uint8List(size)
    ..setRange(0, length, data)
    ..[length] = 0x80;
  final view = ByteData.sublistView(bytes)
    ..setUint64(size - 8, length * 8, order);
  final words = Uint32List(size >> 2);
  for (var i = 0; i < words.length; i++) {
    words[i] = view.getUint32(4 * i, order);
  }
  return words;
}

Uint8List _bytesOf(Uint32List words, Endian order) {
  final view = ByteData(4 * words.length);
  for (final (i, word) in words.indexed) {
    view.setUint32(4 * i, word, order);
  }
  return Uint8List.sublistView(view);
}
