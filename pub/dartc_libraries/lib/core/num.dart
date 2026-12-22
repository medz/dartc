part of 'core.dart';

sealed class num implements Comparable<num> {
  bool operator ==(Object other);
  int get hashCode;
  int compareTo(num other);
  num operator +(num other);
  num operator -(num other);
  num operator *(num other);
  num operator %(num other);
  double operator /(num other);
  int operator ~/(num other);
  num operator -();
  num remainder(num other);
  bool operator <(num other);
  bool operator <=(num other);
  bool operator >(num other);
  bool operator >=(num other);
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
  double roundToDouble();
  double floorToDouble();
  double ceilToDouble();
  double truncateToDouble();
  num clamp(num lowerLimit, num upperLimit);
  int toInt();
  double toDouble();
  String toStringAsFixed(int fractionDigits) =>
      _doubleFixedText(toDouble(), fractionDigits);
  String toStringAsExponential([int? fractionDigits]) =>
      _doubleExponentialText(toDouble(), fractionDigits);
  String toStringAsPrecision(int precision) =>
      _doublePrecisionText(toDouble(), precision);
  String toString();

  static num parse(String input, [@deprecated num onError(String input)?]) =>
      tryParse(input) ??
      (onError ?? (throw FormatException('Not a number', input)))(input);
  static num? tryParse(String input) =>
      _parseInt(input, null) ?? _parseDouble(input);
}
