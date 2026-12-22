part of 'math.dart';

/// A rectangle along the axes, with [left] and [top] its least coordinates.
abstract class _RectangleBase<T extends num> {
  const _RectangleBase();

  T get left;
  T get top;
  T get width;
  T get height;

  T get right => (left + width) as T;
  T get bottom => (top + height) as T;

  Point<T> get topLeft => Point<T>(left, top);
  Point<T> get topRight => Point<T>(right, top);
  Point<T> get bottomLeft => Point<T>(left, bottom);
  Point<T> get bottomRight => Point<T>(right, bottom);

  @override
  String toString() => 'Rectangle ($left, $top) $width x $height';

  @override
  bool operator ==(Object other) =>
      other is Rectangle &&
      left == other.left &&
      top == other.top &&
      right == other.right &&
      bottom == other.bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  /// The points that both rectangles contain, or null if there are none.
  Rectangle<T>? intersection(Rectangle<T> other) {
    final x = max(left, other.left), y = max(top, other.top);
    final width = min(right, other.right) - x;
    final height = min(bottom, other.bottom) - y;
    return width >= 0 && height >= 0
        ? Rectangle<T>(x, y, width as T, height as T)
        : null;
  }

  bool intersects(Rectangle<num> other) =>
      left <= other.right &&
      other.left <= right &&
      top <= other.bottom &&
      other.top <= bottom;

  /// The least rectangle that contains both.
  Rectangle<T> boundingBox(Rectangle<T> other) {
    final x = min(left, other.left), y = min(top, other.top);
    return Rectangle<T>(
      x,
      y,
      (max(right, other.right) - x) as T,
      (max(bottom, other.bottom) - y) as T,
    );
  }

  bool containsRectangle(Rectangle<num> another) =>
      left <= another.left &&
      top <= another.top &&
      right >= another.right &&
      bottom >= another.bottom;

  bool containsPoint(Point<num> another) =>
      left <= another.x &&
      another.x <= right &&
      top <= another.y &&
      another.y <= bottom;
}

/// A rectangle that does not change. A negative width or height becomes zero.
class Rectangle<T extends num> extends _RectangleBase<T> {
  @override
  final T left;
  @override
  final T top;
  @override
  final T width;
  @override
  final T height;

  const Rectangle(this.left, this.top, T width, T height)
    : width = width < 0 ? (width is int ? 0 : 0.0) as T : width,
      height = height < 0 ? (height is int ? 0 : 0.0) as T : height;

  /// The least rectangle that contains [a] and [b].
  factory Rectangle.fromPoints(Point<T> a, Point<T> b) {
    final left = min(a.x, b.x), top = min(a.y, b.y);
    return Rectangle<T>(
      left,
      top,
      (max(a.x, b.x) - left) as T,
      (max(a.y, b.y) - top) as T,
    );
  }
}

/// A rectangle that can move and change its size.
class MutableRectangle<T extends num> extends _RectangleBase<T>
    implements Rectangle<T> {
  @override
  T left;
  @override
  T top;
  T _width;
  T _height;

  MutableRectangle(this.left, this.top, T width, T height)
    : _width = _notNegative(width),
      _height = _notNegative(height);

  factory MutableRectangle.fromPoints(Point<T> a, Point<T> b) {
    final left = min(a.x, b.x), top = min(a.y, b.y);
    return MutableRectangle<T>(
      left,
      top,
      (max(a.x, b.x) - left) as T,
      (max(a.y, b.y) - top) as T,
    );
  }

  @override
  T get width => _width;
  set width(T width) => _width = _notNegative(width);

  @override
  T get height => _height;
  set height(T height) => _height = _notNegative(height);
}

/// [value], or the zero of its type if it is negative.
T _notNegative<T extends num>(T value) =>
    value < 0 ? (value is int ? 0 : 0.0) as T : value;
