part of 'core.dart';

/// An IEEE 754 number of 64 bits. The operators without a body are machine
/// operations that the compiler knows.
abstract final class double extends num {
  static const double nan = 0.0 / 0.0;
  static const double infinity = 1.0 / 0.0;
  static const double negativeInfinity = -infinity;
  static const double minPositive = 5e-324;
  static const double maxFinite = 1.7976931348623157e+308;

  static double parse(String source) =>
      _parseDouble(source) ?? (throw FormatException('Not a double', source));
  static double? tryParse(String source) => _parseDouble(source);

  external double operator +(num other);
  external double operator -(num other);
  external double operator *(num other);
  external double operator /(num other);
  external double operator -();

  external double abs();
  external double floorToDouble();
  external double ceilToDouble();
  external double truncateToDouble();
  String toString() => _doubleText(this);

  /// Equal to the hash code of an int with the same value.
  int get hashCode {
    final whole = truncated(this);
    if (whole.toDouble() == this) return whole;
    final bits = doubleBits(this);
    return bits ^ bits >>> 32;
  }

  int compareTo(num other) {
    if (this < other) return -1;
    if (this > other) return 1;
    if (this == other) {
      if (this != 0 || isNegative == other.isNegative) return 0;
      return isNegative ? -1 : 1;
    }
    if (!isNaN) return -1;
    return other.isNaN ? 0 : 1;
  }

  int operator ~/(num other) => (this / other).truncate();

  double operator %(num other) {
    final rest = remainder(other);
    if (rest > 0) return rest;
    // The sum of zeros of opposite sign is positive.
    return rest == 0 ? rest + 0.0 : rest + other.toDouble().abs();
  }

  double remainder(num other) {
    final divisor = other.toDouble().abs();
    if (!isFinite || divisor.isNaN) return nan;
    final own = abs();
    if (own < divisor) return this;
    final size =
        own / divisor < 4503599627370496 && divisor > 1e-200 && own < 1e200
        ? _restOf(own, divisor)
        : _longRest(doubleBits(own), doubleBits(divisor));
    return isNegative ? -size : size;
  }

  /// What is left of [own], which is not less than [divisor], where the quotient
  /// has at most 52 bits. Rounding can make its whole part too large by one,
  /// and no difference here needs more bits than a double has.
  static double _restOf(double own, double divisor) {
    final count = (own / divisor).truncateToDouble(), product = count * divisor;
    final rest = own - product - productError(count, divisor, product);
    return rest < 0 ? rest + divisor : rest;
  }

  /// Divides the significands of the encoded numbers as integers. Nothing is
  /// left of a division by zero.
  static double _longRest(int own, int divisor) {
    final unit = _significand(divisor), exponent = _exponent(divisor);
    if (unit < 1) return nan;
    var rest = _significand(own) % unit;
    for (var shift = _exponent(own) - exponent; shift > 0; shift -= 10) {
      rest = (rest << (shift < 10 ? shift : 10)) % unit;
    }
    return rest.toDouble() * _powerOfTwo(exponent - 1075);
  }

  /// The number with [bits] is `_significand * 2^(_exponent - 1075)`.
  static int _significand(int bits) {
    final fraction = bits & (1 << 52) - 1;
    return bits >>> 52 == 0 ? fraction : fraction | 1 << 52;
  }

  static int _exponent(int bits) => bits >>> 52 == 0 ? 1 : bits >>> 52;

  /// For an [exponent] from -1074 to 1023.
  static double _powerOfTwo(int exponent) => doubleFromBits(
    exponent < -1022 ? 1 << (exponent + 1074 & 63) : exponent + 1023 << 52,
  );

  bool get isNaN => this != this;
  bool get isInfinite => abs() == infinity;
  bool get isFinite => abs() < infinity;
  bool get isNegative => doubleBits(this) < 0 && !isNaN;

  double get sign => this > 0
      ? 1.0
      : this < 0
      ? -1.0
      : this;

  double roundToDouble() {
    final whole = truncateToDouble();
    // Keeps the sign of a zero, and an infinity as it is.
    if (!((this - whole).abs() >= 0.5)) return whole;
    return isNegative ? whole - 1.0 : whole + 1.0;
  }

  int round() => roundToDouble().truncate();
  int floor() => floorToDouble().truncate();
  int ceil() => ceilToDouble().truncate();
  int toInt() => truncate();
  double toDouble() => this;

  int truncate() {
    if (!isFinite) throw UnsupportedError('Infinity or NaN toInt');
    return truncated(this);
  }
}
