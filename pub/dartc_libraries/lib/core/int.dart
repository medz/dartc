part of 'core.dart';

abstract final class int extends num {
  external const factory int.fromEnvironment(
    String name, {
    int defaultValue = 0,
  });
  int operator &(int other);
  int operator |(int other);
  int operator ^(int other);
  int operator ~();
  int operator <<(int shiftAmount);
  int operator >>(int shiftAmount);
  int operator >>>(int shiftAmount);
  int modPow(int exponent, int modulus);
  int modInverse(int modulus);
  int gcd(int other);
  bool get isEven;
  bool get isOdd;
  int get bitLength;
  int get trailingZeroBitCount;
  int get oneBitCount;
  int toUnsigned(int width);
  int toSigned(int width);
  int operator -();
  int abs();
  int get sign;
  int round();
  int floor();
  int ceil();
  int truncate();
  double roundToDouble();
  double floorToDouble();
  double ceilToDouble();
  double truncateToDouble();
  String toString() => _intText(this);
  String toRadixString(int radix) => _intRadixText(this, radix);

  /// Reads digits of [radix] after an optional sign. Without a radix the
  /// digits are decimal, or after `0x` those of an unsigned word.
  static int parse(String source, {int? radix}) =>
      _parseInt(source, radix) ??
      (throw FormatException('Not an integer', source));
  static int? tryParse(String source, {int? radix}) => _parseInt(source, radix);
}
