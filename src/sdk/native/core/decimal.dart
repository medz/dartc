// The binary interval that rounds to a finite positive double determines its
// shortest decimal. See Giulietti, "The Schubfach way to render doubles".

/// The high and low 63 bits of floor(10^exponent * 2^(125 - binary)) + 1,
/// where binary is floor(log2(10^exponent)).
final class _DecimalPower(final int high, final int low) {
  static const _word = 0x7fffffffffffffff, _limb = 0xffffffff;
  static const first = -292, last = 324;

  static int binary(int exponent) => exponent * 1741647 >> 19;

  /// The upper 64 bits of x * y.
  static int _high(int x, int y) {
    final a = x >>> 32, b = x & _limb, c = y >>> 32, d = y & _limb;
    final cross = a * d + ((b * d) >>> 32);
    return a * c + (cross >>> 32) + ((b * c + (cross & _limb)) >>> 32);
  }

  /// The scaled endpoint rounded to odd, retaining exact even boundaries.
  int scale(int x) {
    final middle = ((high * x) >>> 1) + _high(low, x);
    final top = _high(high, x) + (middle >>> 63);
    return top | ((middle & _word) == 0 ? 0 : 1);
  }

  static final all = _make();

  static List<_DecimalPower> _make() {
    // floor(10^-292 * 2^(159 - binary(-292))), least significant limb first.
    var limbs = [0xdf9b3029, 0x13bb0f7a, 0x25e8e89c, 0xbebcdc4f, 0xff77b1fc];
    final powers = <_DecimalPower>[];
    for (var exponent = first; exponent <= last; exponent++) {
      if (exponent == 0) limbs = [0, 0, 0, 0, 1 << 31];
      final low =
          ((limbs[1] >>> 2 | limbs[2] << 30 | limbs[3] << 62) & _word) + 1;
      final high = (limbs[3] >>> 1 | limbs[4] << 31) + (low >>> 63);
      powers.add(_DecimalPower(high, low & _word));
      // Multiplying by ten and restoring the binary scale is 5 / 2^shift.
      final shift = binary(exponent + 1) - binary(exponent) - 1;
      var previous = 0, carry = 0;
      for (var i = 0; i < limbs.length; i++) {
        final product = limbs[i] * 5 + carry;
        if (i > 0) {
          limbs[i - 1] = (product << (32 - shift) | previous >>> shift) & _limb;
        }
        previous = product & _limb;
        carry = product >>> 32;
      }
      limbs[4] = previous >>> shift | carry << (32 - shift);
    }
    return powers;
  }
}
