part of 'math.dart';

/// A position in two dimensions.
class Point<T extends num> {
  final T x;
  final T y;

  const Point(this.x, this.y);

  @override
  String toString() => 'Point($x, $y)';

  @override
  bool operator ==(Object other) =>
      other is Point && x == other.x && y == other.y;

  @override
  int get hashCode => Object.hash(x, y);

  Point<T> operator +(Point<T> other) =>
      Point<T>((x + other.x) as T, (y + other.y) as T);

  Point<T> operator -(Point<T> other) =>
      Point<T>((x - other.x) as T, (y - other.y) as T);

  /// Throws if [factor] is a double and [T] is [int].
  Point<T> operator *(num factor) =>
      Point<T>((x * factor) as T, (y * factor) as T);

  double get magnitude => sqrt(x * x + y * y);

  double distanceTo(Point<T> other) => sqrt(squaredDistanceTo(other));

  T squaredDistanceTo(Point<T> other) {
    final dx = x - other.x, dy = y - other.y;
    return (dx * dx + dy * dy) as T;
  }
}
