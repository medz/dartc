abstract class Shape() {
  num get area;
}

class Circle(final int radius) implements Shape {
  @override
  num get area => 3 * radius * radius;

  @override
  String toString() => 'circle $radius';
}
