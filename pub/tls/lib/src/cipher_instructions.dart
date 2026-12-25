/// What a processor with instructions for AES does with a block of 16 bytes. The
/// first byte is the lowest of the first lane.
///
/// Each function here has a pragma for a compiler that has the instruction. The
/// bodies are for others, and to check the instructions with. They take their
/// time and look secrets up in memory, so only what [hasCipherInstructions]
/// allows may use these functions for secrets.
library;

import 'dart:typed_data';

/// Whether the compiler and the processor have an instruction for each of these
/// functions.
@pragma('dartc:machine', 'hasCipherInstructions')
bool hasCipherInstructions() => false;

/// One round of AES: substitutes the bytes of [state], turns its rows, mixes its
/// columns and adds [key].
@pragma('dartc:machine', 'cipherRound')
Int32x4 cipherRound(Int32x4 state, Int32x4 key) {
  final bytes = _substituted(state ^ key), mixed = Uint8List(16);
  for (var i = 0; i < 16; i++) {
    int next(int by) => bytes[i & 12 | i + by & 3];
    final own = bytes[i], sum = own ^ next(1);
    mixed[i] = _double(sum) ^ next(1) ^ next(2) ^ next(3);
  }
  return _block(mixed);
}

/// The last round, which mixes nothing.
@pragma('dartc:machine', 'lastCipherRound')
Int32x4 lastCipherRound(Int32x4 state, Int32x4 key) =>
    _block(_substituted(state ^ key));

/// The product of the lower halves of [a] and [b] as polynomials, whose lowest
/// coefficient is the lowest bit.
@pragma('dartc:machine', 'lowProduct')
Int32x4 lowProduct(Int32x4 a, Int32x4 b) => _product(a.x, a.y, b.x, b.y);

/// The product of the upper halves.
@pragma('dartc:machine', 'highProduct')
Int32x4 highProduct(Int32x4 a, Int32x4 b) => _product(a.z, a.w, b.z, b.w);

/// The bytes of [value] from the last to the first.
@pragma('dartc:machine', 'reversedBytes')
Int32x4 reversedBytes(Int32x4 value) =>
    _block(Uint8List.fromList(_bytes(value).reversed.toList()));

Uint8List _bytes(Int32x4 value) =>
    Uint8List.sublistView(Int32x4List(1)..[0] = value);

Int32x4 _block(Uint8List bytes) => Int32x4List.sublistView(bytes)[0];

Int32x4 _product(int a0, int a1, int b0, int b1) {
  final a = _bits(a0, a1), b = _bits(b0, b1);
  var product = BigInt.zero;
  for (var i = 0; i < 64; i++) {
    if ((b >> i).isOdd) product ^= a << i;
  }
  int lane(int i) => (product >> 32 * i).toUnsigned(32).toInt();
  return Int32x4(lane(0), lane(1), lane(2), lane(3));
}

BigInt _bits(int low, int high) =>
    BigInt.from(high).toUnsigned(32) << 32 | BigInt.from(low).toUnsigned(32);

/// The bytes of [state] substituted, where row `i` has turned by `i` columns.
Uint8List _substituted(Int32x4 state) {
  final bytes = _bytes(state);
  return Uint8List.fromList([
    for (var i = 0; i < 16; i++) _substitutes[bytes[5 * i & 15]],
  ]);
}

/// What each byte becomes: its inverse in the field of 256 numbers, or zero,
/// added to itself turned by one to four bits, and to 0x63.
final _substitutes = () {
  final result = Uint8List(256)..[0] = 0x63;
  // 3 has every other number as a power, and 0xf6 is its inverse.
  var power = 1, inverse = 1;
  do {
    power ^= _double(power);
    inverse ^= inverse << 1;
    inverse ^= inverse << 2;
    inverse = (inverse ^ inverse << 4) & 255;
    if (inverse > 127) inverse ^= 9;
    final all = inverse * 0x101;
    result[power] =
        (all ^ all >> 4 ^ all >> 5 ^ all >> 6 ^ all >> 7) & 255 ^ 0x63;
  } while (power != 1);
  return result;
}();

/// Twice the number [x] of the field with 256.
int _double(int x) => (x << 1 ^ (x >> 7) * 0x11b) & 255;
