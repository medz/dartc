/// The upper half of a product of words.
library;

/// The upper 64 bits of the product of two words without signs.
@pragma('dartc:machine', 'multiplyHigh')
@pragma('vm:prefer-inline')
int multiplyHigh(int a, int b) {
  const half = 0xffffffff;
  final x = a & half, y = a >>> 32, u = b & half, v = b >>> 32;
  final middle = y * u + (x * u >>> 32);
  final other = x * v + (middle & half);
  return y * v + (middle >>> 32) + (other >>> 32);
}
