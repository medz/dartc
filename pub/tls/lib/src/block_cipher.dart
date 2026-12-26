/// The ciphers of files that a password protects. No connection uses them.
///
/// They are written for few bytes: none looks up a secret in a table, and none
/// is fast.
library;

import 'dart:typed_data';

/// A cipher of blocks, of which each goes into the next one (CBC).
sealed class BlockCipher(
  /// The words of 64 bits in a block.
  final int _words,
) {
  void _decrypt(Int64List block);

  /// How many bytes a block has.
  int get blockBytes => 8 * _words;

  /// What became [data] after the block [first], without the bytes that fill
  /// the last block. [RFC 8018, 6.1.1](https://www.rfc-editor.org/rfc/rfc8018#section-6.1.1)
  ///
  /// Null if there are other bytes than those at the end, as there mostly are
  /// with another key.
  Uint8List? decrypt(Uint8List data, Uint8List first) {
    final size = blockBytes, length = data.length;
    if (first.length != size || length == 0 || length % size != 0) return null;
    final block = Int64List(_words), last = Int64List(_words);
    final from = ByteData.sublistView(data),
        start = ByteData.sublistView(first);
    for (var i = 0; i < _words; i++) {
      last[i] = start.getInt64(8 * i);
    }
    final text = Uint8List(length), to = ByteData.sublistView(text);
    for (var at = 0; at < length; at += size) {
      for (var i = 0; i < _words; i++) {
        block[i] = from.getInt64(at + 8 * i);
      }
      _decrypt(block);
      for (var i = 0; i < _words; i++) {
        to.setInt64(at + 8 * i, block[i] ^ last[i]);
        last[i] = from.getInt64(at + 8 * i);
      }
    }
    final rest = text.last;
    if (rest == 0 || rest > size) return null;
    for (var i = length - rest; i < length; i++) {
      if (text[i] != rest) return null;
    }
    return Uint8List.sublistView(text, 0, length - rest);
  }
}

/// AES with a key of 16, 24 or 32 bytes.
/// [FIPS 197](https://doi.org/10.6028/NIST.FIPS.197-upd1)
///
/// It computes with the eight bytes of a word at once, each a polynomial.
final class Aes(Uint8List key) extends BlockCipher {
  /// Two words for each round, and two for the start.
  final Int64List _keys = _expand(key);

  /// The bytes of a block in their next order, and in their last one.
  final _next = Uint8List(16);
  final _last = Uint8List(16);

  this : super(2);

  static const _ones = 0x0101010101010101;

  static Int64List _expand(Uint8List key) {
    final bytes = Uint8List(16 * (key.length ~/ 4 + 7))..setAll(0, key);
    final words = ByteData.sublistView(bytes), size = key.length;
    var constant = 1;
    for (var at = size; at < bytes.length; at += 4) {
      var word = words.getUint32(at - 4);
      if (at % size == 0) {
        word = _substituted(word << 8 & 0xffffffff | word >>> 24);
        word ^= constant << 24;
        constant = _doubled(constant);
      } else if (size == 32 && at % size == 16) {
        word = _substituted(word);
      }
      words.setUint32(at, words.getUint32(at - size) ^ word);
    }
    final keys = Int64List(bytes.length ~/ 8);
    for (var i = 0; i < keys.length; i++) {
      keys[i] = words.getInt64(8 * i);
    }
    return keys;
  }

  @override
  void _decrypt(Int64List block) {
    final next = ByteData.sublistView(_next),
        last = ByteData.sublistView(_last);
    var i = _keys.length - 2;
    last
      ..setInt64(0, block[0] ^ _keys[i])
      ..setInt64(8, block[1] ^ _keys[i + 1]);
    for (i -= 2; i >= 0; i -= 2) {
      // Each row moves by its number.
      for (var j = 0; j < 16; j++) {
        _next[j] = _last[j - 4 * (j & 3) & 15];
      }
      for (var j = 0; j < 2; j++) {
        final word = _restored(next.getInt64(8 * j)) ^ _keys[i + j];
        last.setInt64(8 * j, i == 0 ? word : _unmixed(word));
      }
    }
    block
      ..[0] = last.getInt64(0)
      ..[1] = last.getInt64(8);
  }

  /// Each byte of [x] times two.
  static int _doubled(int x) =>
      (x & 0x7f * _ones) << 1 ^ (x >>> 7 & _ones) * 0x1b;

  /// The product of each byte of [a] and that of [b].
  static int _product(int a, int b) {
    var product = 0;
    for (var i = 0; i < 8; i++) {
      product = _doubled(product) ^ a & (b >>> 7 - i & _ones) * 255;
    }
    return product;
  }

  /// The inverse of each byte of [x], which is its power with 254.
  static int _inverse(int x) {
    var power = x;
    for (var i = 0; i < 6; i++) {
      power = _product(_product(power, power), x);
    }
    return _product(power, power);
  }

  /// Each byte of [x] turned left by [n].
  static int _turned(int x, int n) =>
      (x & (0xff >> n) * _ones) << n | x >>> 8 - n & ((1 << n) - 1) * _ones;

  /// What the box of substitutions has for the four bytes of [x].
  static int _substituted(int x) {
    final y = _inverse(x);
    return y ^
        _turned(y, 1) ^
        _turned(y, 2) ^
        _turned(y, 3) ^
        _turned(y, 4) ^
        0x63636363;
  }

  /// The eight bytes for which that box has those of [x].
  static int _restored(int x) {
    final y = x ^ 0x63 * _ones;
    return _inverse(_turned(y, 1) ^ _turned(y, 3) ^ _turned(y, 6));
  }

  /// The two columns of [x] before they were mixed.
  static int _unmixed(int x) {
    // The bytes of a column turned by one and by two places.
    int one(int x) =>
        (x & 0x00ffffff00ffffff) << 8 | x >>> 24 & 0x000000ff000000ff;
    int two(int x) =>
        (x & 0x0000ffff0000ffff) << 16 | x >>> 16 & 0x0000ffff0000ffff;
    final y = x ^ _doubled(_doubled(x ^ two(x))), z = y ^ one(y);
    return _doubled(z) ^ one(y) ^ two(z);
  }
}

/// DES three times, with three keys of 8 bytes, or once with one.
/// [SP 800-67](https://doi.org/10.6028/NIST.SP.800-67r2)
final class Des(Uint8List key) extends BlockCipher {
  /// The 16 keys of each time, in the order in which they are used.
  final List<Int64List> _keys = _expand(key);

  this : super(1);

  static List<Int64List> _expand(Uint8List key) {
    final data = ByteData.sublistView(key), all = <Int64List>[];
    for (var at = key.length - 8; at >= 0; at -= 8) {
      final both = _picked(data.getInt64(at), 64, _firstChoice);
      var left = both >>> 28, right = both & 0xfffffff;
      final keys = Int64List(16);
      // The second time encrypts, and the others decrypt.
      final isBackward = at != 8;
      for (var i = 0; i < 16; i++) {
        final by = i < 2 || i == 8 || i == 15 ? 1 : 2;
        left = (left << by | left >>> 28 - by) & 0xfffffff;
        right = (right << by | right >>> 28 - by) & 0xfffffff;
        keys[isBackward ? 15 - i : i] = _picked(
          left << 28 | right,
          56,
          _secondChoice,
        );
      }
      all.add(keys);
    }
    return all;
  }

  @override
  void _decrypt(Int64List block) {
    var value = block[0];
    for (final keys in _keys) {
      value = _picked(value, 64, _start);
      var left = value >>> 32, right = value & 0xffffffff;
      for (var i = 0; i < 16; i++) {
        (left, right) = (right, left ^ _mixed(right, keys[i]));
      }
      value = _picked(right << 32 | left, 64, _end);
    }
    block[0] = value;
  }

  /// What a round makes of a half with its [key].
  static int _mixed(int half, int key) {
    // The last bit goes around to the front, and the first one to the end.
    final wide = (half & 1) << 33 | half << 1 | half >>> 31;
    var result = 0;
    for (var i = 0; i < 8; i++) {
      final six = (wide >>> 28 - 4 * i ^ key >>> 42 - 6 * i) & 63;
      // The outer two bits choose a row, all of which are read.
      final high = -(six >>> 5), low = -(six & 1);
      int chosen(int a, int b, int mask) => a ^ (a ^ b) & mask;
      final row = chosen(
        chosen(_boxes[4 * i], _boxes[4 * i + 1], low),
        chosen(_boxes[4 * i + 2], _boxes[4 * i + 3], low),
        high,
      );
      result = result << 4 | row >>> 4 * (15 - (six >>> 1 & 15)) & 15;
    }
    return _picked(result, 32, _spread);
  }

  /// The bits of [value] at [places], of which one is the highest of [width].
  static int _picked(int value, int width, List<int> places) {
    var result = 0;
    for (final place in places) {
      result = result << 1 | value >>> width - place & 1;
    }
    return result;
  }

  static final _start = [
    for (final last in const [58, 60, 62, 64, 57, 59, 61, 63])
      for (var i = 0; i < 8; i++) last - 8 * i,
  ];

  /// Undoes [_start].
  static final _end = [for (var i = 1; i <= 64; i++) _start.indexOf(i) + 1];

  static const _firstChoice = [
    ...[57, 49, 41, 33, 25, 17, 9, 1, 58, 50, 42, 34, 26, 18],
    ...[10, 2, 59, 51, 43, 35, 27, 19, 11, 3, 60, 52, 44, 36],
    ...[63, 55, 47, 39, 31, 23, 15, 7, 62, 54, 46, 38, 30, 22],
    ...[14, 6, 61, 53, 45, 37, 29, 21, 13, 5, 28, 20, 12, 4],
  ];

  static const _secondChoice = [
    ...[14, 17, 11, 24, 1, 5, 3, 28, 15, 6, 21, 10],
    ...[23, 19, 12, 4, 26, 8, 16, 7, 27, 20, 13, 2],
    ...[41, 52, 31, 37, 47, 55, 30, 40, 51, 45, 33, 48],
    ...[44, 49, 39, 56, 34, 53, 46, 42, 50, 36, 29, 32],
  ];

  static const _spread = [
    ...[16, 7, 20, 21, 29, 12, 28, 17, 1, 15, 23, 26, 5, 18, 31, 10],
    ...[2, 8, 24, 14, 32, 27, 3, 9, 19, 13, 30, 6, 22, 11, 4, 25],
  ];

  /// Four rows of 16 times four bits for each box.
  static final _boxes = Int64List.fromList(const [
    0xe4d12fb83a6c5907, 0x0f74e2d1a6cb9538, //
    0x41e8d62bfc973a50, 0xfc8249175b3ea06d,
    0xf18e6b34972dc05a, 0x3d47f28ec01a69b5,
    0x0e7ba4d158c6932f, 0xd8a13f42b67c05e9,
    0xa09e63f51dc7b428, 0xd709346a285ecbf1,
    0xd6498f30b12c5ae7, 0x1ad069874fe3b52c,
    0x7de3069a1285bc4f, 0xd8b56f03472c1ae9,
    0xa690cb7df13e5284, 0x3f06a1d8945bc72e,
    0x2c417ab6853fd0e9, 0xeb2c47d150fa3986,
    0x421bad78f9c5630e, 0xb8c71e2d6f09a453,
    0xc1af92680d34e75b, 0xaf427c9561de0b38,
    0x9ef528c3704a1db6, 0x432c95fabe17608d,
    0x4b2ef08d3c975a61, 0xd0b7491ae35c2f86,
    0x14bdc37eaf680592, 0x6bd814a7950fe23c,
    0xd2846fb1a93e50c7, 0x1fd8a374c56b0e92,
    0x7b419ce206adf358, 0x21e74a8dfc90356b,
  ]);
}

/// RC2 with a key of 40 bits, for the certificates of old files.
/// [RFC 2268](https://www.rfc-editor.org/rfc/rfc2268)
///
/// Anybody can try all of these keys, so that they are no secret. This one
/// therefore looks things up in a table.
final class WeakRc2(Uint8List key) extends BlockCipher {
  final Uint16List _keys = _expand(key);

  this : super(1);

  static Uint16List _expand(Uint8List key) {
    final bytes = Uint8List(128)..setAll(0, key), size = key.length;
    for (var i = size; i < 128; i++) {
      bytes[i] = _digits[bytes[i - 1] + bytes[i - size] & 255];
    }
    bytes[128 - size] = _digits[bytes[128 - size]];
    for (var i = 127 - size; i >= 0; i--) {
      bytes[i] = _digits[bytes[i + 1] ^ bytes[i + size]];
    }
    final keys = Uint16List(64);
    for (var i = 0; i < 64; i++) {
      keys[i] = bytes[2 * i] | bytes[2 * i + 1] << 8;
    }
    return keys;
  }

  @override
  void _decrypt(Int64List block) {
    final bytes = ByteData(8)..setInt64(0, block[0]), words = Uint16List(4);
    for (var i = 0; i < 4; i++) {
      words[i] = bytes.getUint16(2 * i, Endian.little);
    }
    for (var i = 63; i >= 0; i--) {
      final at = i & 3;
      final x = words[at - 1 & 3], y = words[at - 2 & 3], z = words[at - 3 & 3];
      final by = const [1, 2, 3, 5][at], word = words[at];
      words[at] =
          (word >>> by | word << 16 - by) - _keys[i] - (x & y) - (~x & z);
      if (i == 44 || i == 20) {
        for (var j = 3; j >= 0; j--) {
          words[j] -= _keys[words[j - 1 & 3] & 63];
        }
      }
    }
    for (var i = 0; i < 4; i++) {
      bytes.setUint16(2 * i, words[i], Endian.little);
    }
    block[0] = bytes.getInt64(0);
  }

  /// All bytes in an order that the digits of pi give.
  static final _digits = _bytesOf(const [
    0xd978f9c419ddb5ed, 0x28e9fd794aa0d89d, //
    0xc67e37832b76538e, 0x624c6488448bfba2,
    0x179a59f587b34f13, 0x61456d8d09817d32,
    0xbd8f40eb86b77b0b, 0xf09521225c6b4e82,
    0x54d66593ce60b21c, 0x7356c014a78cf1dc,
    0x1275ca1f3bbee4d1, 0x423dd430a33cb626,
    0x6fbf0eda46690757, 0x27f21d9bbc944303,
    0xf811c7f690ef3ee7, 0x06c3d52fc8661ed7,
    0x08e8eade8052eef7, 0x84aa72ac354d6a2a,
    0x961ad2715a154974, 0x4b9fd05e0418a4ec,
    0xc2e0416e0f51cbcc, 0x2491af50a1f47039,
    0x997c3a8523b8b47a, 0xfc02365b25559731,
    0x2d5dfa98e38a92ae, 0x05df2910676cbac9,
    0xd300e6cfe19ea82c, 0x6316013f58e289a9,
    0x0d38341bab33ffb0, 0xbb480c5fb9b1cd2e,
    0xc5f3db47e5a59c77, 0x0aa62068fe7fc1ad,
  ]);

  static Uint8List _bytesOf(List<int> words) {
    final bytes = Uint8List(8 * words.length);
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i < words.length; i++) {
      data.setInt64(8 * i, words[i]);
    }
    return bytes;
  }
}
