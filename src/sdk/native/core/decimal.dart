// The binary interval that rounds to a finite positive double determines its
// shortest decimal. See Giulietti, "The Schubfach way to render doubles".

const _mask63 = 0x7fffffffffffffff, _mask32 = 0xffffffff;

/// The high and low 63 bits of floor(10^exponent * 2^(125 - binary)) + 1,
/// where binary is floor(log2(10^exponent)).
final class _DecimalPower(final int high, final int low) {
  static int binaryExponent(int exponent) => exponent * 1741647 >> 19;

  /// The upper 64 bits of x * y.
  static int _high(int x, int y) {
    final a = x >>> 32, b = x & _mask32, c = y >>> 32, d = y & _mask32;
    final cross = a * d + ((b * d) >>> 32);
    return a * c + (cross >>> 32) + ((b * c + (cross & _mask32)) >>> 32);
  }

  /// The scaled endpoint rounded to odd, retaining exact even boundaries.
  int scale(int x) {
    final middle = ((high * x) >>> 1) + _high(low, x);
    final top = _high(high, x) + (middle >>> 63);
    return top | ((middle & _mask63) == 0 ? 0 : 1);
  }

  // The normalized 160 bits of 10^-292, least significant word first.
  static final _belowOne = _DecimalPowers(-292, [
    0xdf9b3029,
    0x13bb0f7a,
    0x25e8e89c,
    0xbebcdc4f,
    0xff77b1fc,
  ]);
  static final _aboveOne = _DecimalPowers(0, [0, 0, 0, 0, 1 << 31]);

  static _DecimalPower at(int exponent) {
    // Through 5^27 the whole significand fits in the high 63-bit limb.
    if (exponent >= 0 && exponent <= 27) {
      var five = 1, factor = 5;
      for (var n = exponent; n > 0; n >>= 1) {
        if (n.isOdd) five *= factor;
        factor *= factor;
      }
      return _DecimalPower(
        five << (62 + exponent - binaryExponent(exponent)),
        1,
      );
    }
    return (exponent < 0 ? _belowOne : _aboveOne).at(exponent);
  }
}

/// Successive normalized powers, generated up to the exponent requested.
final class _DecimalPowers(final int first, final List<int> limbs) {
  final _powers = <_DecimalPower>[];

  _DecimalPower at(int exponent) {
    final index = exponent - first;
    while (_powers.length <= index) {
      final power = first + _powers.length;
      final low =
          ((limbs[1] >>> 2 | limbs[2] << 30 | limbs[3] << 62) & _mask63) + 1;
      final high = (limbs[3] >>> 1 | limbs[4] << 31) + (low >>> 63);
      _powers.add(_DecimalPower(high, low & _mask63));
      // Multiplying by ten and restoring the binary scale is 5 / 2^shift.
      final shift =
          _DecimalPower.binaryExponent(power + 1) -
          _DecimalPower.binaryExponent(power) -
          1;
      var previous = 0, carry = 0;
      for (var i = 0; i < limbs.length; i++) {
        final product = limbs[i] * 5 + carry;
        if (i > 0) {
          limbs[i - 1] =
              (product << (32 - shift) | previous >>> shift) & _mask32;
        }
        previous = product & _mask32;
        carry = product >>> 32;
      }
      limbs[4] = previous >>> shift | carry << (32 - shift);
    }
    return _powers[index];
  }
}
