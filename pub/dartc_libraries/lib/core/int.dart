part of 'core.dart';

/// A 64-bit integer in two's complement. The operators without a body are
/// machine operations that the compiler knows.
abstract final class int extends num {
  external const factory int.fromEnvironment(
    String name, {
    int defaultValue = 0,
  });

  /// Reads digits of [radix] after an optional sign. Without a radix the
  /// digits are decimal, or after `0x` those of an unsigned word.
  static int parse(String source, {int? radix}) =>
      _parseInt(source, radix) ??
      (throw FormatException('Not an integer', source));
  static int? tryParse(String source, {int? radix}) => _parseInt(source, radix);

  external int operator &(int other);
  external int operator |(int other);
  external int operator ^(int other);
  external int operator ~();
  external int operator <<(int shiftAmount);
  external int operator >>(int shiftAmount);
  external int operator >>>(int shiftAmount);
  external int operator -();

  external double toDouble();
  String toString() => _intText(this);
  String toRadixString(int radix) => _intRadixText(this, radix);

  /// Equal to the hash code of a double with the same value.
  int get hashCode => this;

  int compareTo(num other) => other is int
      ? (this < other
            ? -1
            : this > other
            ? 1
            : 0)
      : -other.compareTo(this);

  num remainder(num other) =>
      other is int ? this - this ~/ other * other : toDouble().remainder(other);

  bool get isEven => this & 1 == 0;
  bool get isOdd => this & 1 != 0;
  bool get isNaN => false;
  bool get isInfinite => false;
  bool get isFinite => true;
  bool get isNegative => this < 0;

  int get bitLength => 64 - leadingZeros(this ^ this >> 63);
  int get trailingZeroBitCount => trailingZeros(this);
  int get oneBitCount => oneBits(this);

  int toUnsigned(int width) => this & (1 << width) - 1;

  int toSigned(int width) {
    final sign = 1 << width - 1;
    return (this & sign - 1) - (this & sign);
  }

  int abs() => this < 0 ? -this : this;
  int get sign => this >> 63 | -this >>> 63;

  int round() => this;
  int floor() => this;
  int ceil() => this;
  int truncate() => this;
  int toInt() => this;
  double roundToDouble() => toDouble();
  double floorToDouble() => toDouble();
  double ceilToDouble() => toDouble();
  double truncateToDouble() => toDouble();

  int gcd(int other) {
    var a = abs();
    var b = other.abs();
    if (a == 0) return b;
    if (b == 0) return a;
    final common = trailingZeros(a | b);
    a = a >>> trailingZeros(a);
    b = b >>> trailingZeros(b);
    // Both stay odd, so their difference is even.
    while (a != b) {
      final difference = a - b;
      if (difference < 0) b = a;
      a = difference.abs() >> trailingZeros(difference);
    }
    return a << common;
  }

  int modPow(int exponent, int modulus) {
    RangeError.checkNotNegative(exponent, 'exponent');
    if (modulus <= 0) throw RangeError.range(modulus, 1, null, 'modulus');
    var result = 1 % modulus;
    var power = this % modulus;
    if (modulus <= 1 << 31) {
      for (var rest = exponent; rest != 0; rest >>= 1) {
        if (rest.isOdd) result = result * power % modulus;
        power = power * power % modulus;
      }
      return result;
    }
    for (var rest = exponent; rest != 0; rest >>= 1) {
      if (rest.isOdd) result = _multiply(result, power, modulus);
      power = _multiply(power, power, modulus);
    }
    return result;
  }

  /// The product of [a] and [b], which are below [modulus], modulo [modulus].
  static int _multiply(int a, int b, int modulus) {
    // A sum of two numbers below 2^63 fits in an unsigned word, so a result
    // that looks negative is also too large.
    var sum = 0;
    for (var bit = 1 << b.bitLength - 1; bit != 0; bit >>= 1) {
      sum += sum;
      if (sum < 0 || sum >= modulus) sum -= modulus;
      if (b & bit != 0) {
        sum += a;
        if (sum < 0 || sum >= modulus) sum -= modulus;
      }
    }
    return sum;
  }

  int modInverse(int modulus) {
    if (modulus <= 0) throw RangeError.range(modulus, 1, null, 'modulus');
    var a = this % modulus;
    var b = modulus;
    // a = this * x and b = this * y, both modulo modulus.
    var x = 1;
    var y = 0;
    while (a > 1) {
      final quotient = b ~/ a;
      (a, b) = (b - quotient * a, a);
      (x, y) = (y - quotient * x, x);
    }
    if (a == 0 && modulus != 1) throw Exception('Not coprime');
    return x % modulus;
  }
}
