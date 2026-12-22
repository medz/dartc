/// Constants and functions of real numbers, and a source of random ones.
library dart.math;

import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/system.dart' show fillRandom;

part 'point.dart';
part 'random.dart';
part 'rectangle.dart';

const double e = 2.718281828459045;
const double ln10 = 2.302585092994046;
const double ln2 = 0.6931471805599453;
const double log2e = 1.4426950408889634;
const double log10e = 0.4342944819032518;
const double pi = 3.1415926535897932;
const double sqrt1_2 = 0.7071067811865476;
const double sqrt2 = 1.4142135623730951;

/// The lesser of [a] and [b], where -0.0 is less than 0.0. NaN if either is.
T min<T extends num>(T a, T b) {
  if (a < b) return a;
  if (b < a) return b;
  // Equal numbers can differ in the sign of zero. The others are not ordered.
  return (a == b ? a.isNegative : a.isNaN) ? a : b;
}

/// The larger of [a] and [b], where 0.0 is more than -0.0. NaN if either is.
T max<T extends num>(T a, T b) {
  if (a > b) return a;
  if (b > a) return b;
  return (a == b ? !a.isNegative : a.isNaN) ? a : b;
}

/// An int if both are ints and [exponent] is not negative, wrapped to 64 bits.
num pow(num x, num exponent) => x is int && exponent is int && exponent >= 0
    ? _integerPower(x, exponent)
    : power(x.toDouble(), exponent.toDouble());

int _integerPower(int x, int exponent) {
  var result = 1, square = x;
  for (var rest = exponent; rest != 0; rest >>= 1) {
    if (rest & 1 != 0) result *= square;
    square *= square;
  }
  return result;
}

double sqrt(num x) => squareRoot(x.toDouble());
double exp(num x) => exponential(x.toDouble());
double log(num x) => logarithm(x.toDouble());
double sin(num radians) => sine(radians.toDouble());
double cos(num radians) => cosine(radians.toDouble());
double tan(num radians) => tangent(radians.toDouble());
double asin(num x) => arcSine(x.toDouble());
double acos(num x) => arcCosine(x.toDouble());
double atan(num x) => arcTangent(x.toDouble());

/// The angle of the vector ([b], [a]), with the sign of [a].
double atan2(num a, num b) => arcTangent2(a.toDouble(), b.toDouble());
