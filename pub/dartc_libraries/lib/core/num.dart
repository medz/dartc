part of 'core.dart';

/// An [int] or a [double]. An operator whose operands differ in kind works on
/// doubles, except that comparisons are exact.
sealed class num implements Comparable<num> {
  static num parse(
    String input, [
    @deprecated num Function(String input)? onError,
  ]) =>
      tryParse(input) ??
      (onError ?? (throw FormatException('Not a number', input)))(input);
  static num? tryParse(String input) =>
      _parseInt(input, null) ?? _parseDouble(input);

  external bool operator ==(Object other);
  external num operator +(num other);
  external num operator -(num other);
  external num operator *(num other);
  external num operator %(num other);
  external double operator /(num other);
  external int operator ~/(num other);
  external bool operator <(num other);
  external bool operator <=(num other);
  external bool operator >(num other);
  external bool operator >=(num other);

  num operator -();
  num remainder(num other);
  int get hashCode;
  int compareTo(num other);

  bool get isNaN;
  bool get isNegative;
  bool get isInfinite;
  bool get isFinite;

  num abs();
  num get sign;
  int round();
  int floor();
  int ceil();
  int truncate();
  int toInt();
  double roundToDouble();
  double floorToDouble();
  double ceilToDouble();
  double truncateToDouble();
  double toDouble();

  num clamp(num lowerLimit, num upperLimit) {
    if (this is int && lowerLimit is int && upperLimit is int) {
      if (lowerLimit <= upperLimit) {
        if (this < lowerLimit) return lowerLimit;
        return this > upperLimit ? upperLimit : this;
      }
    }
    if (lowerLimit.compareTo(upperLimit) > 0) {
      throw ArgumentError.value(
        lowerLimit,
        'lowerLimit',
        'Must not be above the upper limit $upperLimit',
      );
    }
    if (compareTo(lowerLimit) < 0) return lowerLimit;
    if (compareTo(upperLimit) > 0) return upperLimit;
    return this;
  }

  String toStringAsFixed(int fractionDigits) =>
      _doubleFixedText(toDouble(), fractionDigits);
  String toStringAsExponential([int? fractionDigits]) =>
      _doubleExponentialText(toDouble(), fractionDigits);
  String toStringAsPrecision(int precision) =>
      _doublePrecisionText(toDouble(), precision);
  String toString();
}

/// `==` where the left operand is an int, which then needs no object.
bool _integerEquals(int a, Object? b) =>
    b is int ? a == b : b is double && a == b;

/// `==` where the left operand is a double.
bool _doubleEquals(double a, Object? b) =>
    b is double ? a == b : b is int && a == b;
