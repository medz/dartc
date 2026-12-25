import 'package:test/test.dart';
import 'package:tls/src/multiply_high.dart';

void main() {
  test('the upper half of a product is that of 128 bits', () {
    final words = [
      for (final n in [0, 1, 19, 1 << 31, 1 << 32, 1 << 51, 1 << 63]) ...[
        n - 1,
        n,
        n + 1,
        ~(n >>> 1),
      ],
    ];
    // Random words by the generator of SplitMix64.
    for (var i = 1; i <= 60; i++) {
      var z = i * 0x9e3779b97f4a7c15;
      z = (z ^ z >>> 30) * 0xbf58476d1ce4e5b9;
      z = (z ^ z >>> 27) * 0x94d049bb133111eb;
      words.add((z ^ z >>> 31) >>> i % 3 * 21);
    }
    BigInt unsigned(int word) => BigInt.from(word).toUnsigned(64);
    for (final a in words) {
      for (final b in words) {
        final product = unsigned(a) * unsigned(b);
        expect(unsigned(multiplyHigh(a, b)), product >> 64, reason: '$a, $b');
        // The compiler takes both halves from one instruction.
        final low = a * b, high = multiplyHigh(a, b);
        expect(unsigned(high) << 64 | unsigned(low), product);
      }
    }
  });
}
