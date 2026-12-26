part of '../dartc_optimize.dart';

/// The cipher AES of
/// [FIPS 197](https://doi.org/10.6028/NIST.FIPS.197-upd1), by its definition.
abstract final class _CipherBox() {
  /// What each byte of a column is multiplied by, from the one that becomes the
  /// byte itself.
  static const factors = [2, 3, 1, 1];

  /// Which byte of a block, multiplied by the factor [k], goes to byte [i]. Row
  /// `r` of the four turns left by `r` columns first.
  static int source(int i, int k) {
    final row = (i & 3) + k & 3;
    return row + 4 * ((i >> 2) + row & 3);
  }

  /// The product of polynomials modulo x^8 + x^4 + x^3 + x + 1.
  static int times(int a, int b) {
    var product = 0;
    for (; a != 0; a >>= 1) {
      if (a & 1 != 0) product ^= b;
      b = b << 1 ^ (b >> 7) * 0x11b;
    }
    return product;
  }

  /// What the cipher substitutes for each byte: its inverse, or zero for zero,
  /// plus that turned left by one to four bits, plus 0x63.
  static final substitutes = Uint8List.fromList([
    for (var i = 0; i < 256; i++)
      () {
        var inverse = i;
        // The power 254 is six squares, each times the byte, and one more.
        for (var j = 0; j < 6; j++) {
          inverse = times(times(inverse, inverse), i);
        }
        inverse = times(inverse, inverse);
        final twice = inverse * 0x101;
        return inverse ^
            twice >> 7 ^
            twice >> 6 ^
            twice >> 5 ^
            twice >> 4 ^
            0x63;
      }(),
  ]);
}
