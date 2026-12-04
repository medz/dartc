// What numbers do where their kind is known only when the program runs.
import 'machine.dart';
import 'objects.dart' show floatBits, intToFloat;

/// A difference with the sign of [integer] minus [floating].
double intDoubleDifference(int integer, double floating) {
  // Truncate toward zero so both parts fit in a double exactly. Subtracting
  // the high part is exact nearby. Farther away, rounding cannot change order.
  final high = (integer + ((integer >> 63) & 2047)) & -2048;
  return intToFloat(integer - high) - (floating - intToFloat(high));
}

/// Whether [a] and [b] are the same object; numbers are by their bits.
///
/// The same reference is the same object, and only numbers can be the same
/// without it, so most calls need nothing more than the comparison.
bool sameObjects(Object? a, Object? b) =>
    isSame(a, b) || a is num && _sameNumbers(a, b);

bool _sameNumbers(num a, Object? b) {
  if (a is int) return b is int && a == b;
  return b is double && _sameDoubles(a as double, b);
}

bool _sameDoubles(double a, double b) => floatBits(a) == floatBits(b);

double numToDouble(num value) {
  if (value is double) return value;
  return value is int ? value.toDouble() : 0.0;
}

num numNegate(num value) {
  if (value is int) return -value;
  return -numToDouble(value);
}

num numAdd(num a, num b) {
  if (a is int && b is int) return a + b;
  return numToDouble(a) + numToDouble(b);
}

num numSubtract(num a, num b) {
  if (a is int && b is int) return a - b;
  return numToDouble(a) - numToDouble(b);
}

num numMultiply(num a, num b) {
  if (a is int && b is int) return a * b;
  return numToDouble(a) * numToDouble(b);
}

double numDivide(num a, num b) => numToDouble(a) / numToDouble(b);

int numTruncate(num a, num b) {
  if (a is int && b is int) return a ~/ b;
  return numToDouble(a) ~/ numToDouble(b);
}

num numModulo(num a, num b) {
  if (a is int && b is int) return a % b;
  return numToDouble(a) % numToDouble(b);
}

bool numLess(num a, num b) {
  // Keep integer comparisons small enough to inline into compareTo.
  if (a is int && b is int) return a < b;
  return _numBefore(a, b, false);
}

bool numLessOrEqual(num a, num b) => _numBefore(a, b, true);

bool _numBefore(num a, num b, bool orEqual) {
  if (a is int) {
    if (b is int) return orEqual ? a <= b : a < b;
    final difference = intDoubleDifference(a, b as double);
    return orEqual ? difference <= 0.0 : difference < 0.0;
  }
  final left = a as double;
  if (b is int) {
    final difference = intDoubleDifference(b, left);
    return orEqual ? difference >= 0.0 : difference > 0.0;
  }
  final right = b as double;
  return orEqual ? left <= right : left < right;
}
