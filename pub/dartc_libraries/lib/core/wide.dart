part of 'core.dart';

/// Arithmetic with words that have no sign. The compiler has one instruction
/// for each of these.

/// The upper 64 bits of the product of two words.
int _multiplyHigh(int a, int b) {
  const half = 0xffffffff;
  final x = a & half, y = a >>> 32, u = b & half, v = b >>> 32;
  final middle = y * u + (x * u >>> 32);
  final other = x * v + (middle & half);
  return y * v + (middle >>> 32) + (other >>> 32);
}

/// The bit that [sum] carries, which is the low word of another word added to
/// [term]: one if it is less than that, or else zero.
int _carryOf(int sum, int term) => sum ^ _signBit < term ^ _signBit ? 1 : 0;
