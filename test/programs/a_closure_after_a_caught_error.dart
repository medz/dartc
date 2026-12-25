// A loop first makes a call that throws and then a closure of one of several
// classes. The frame holds that closure, and it has to be ready on the way
// from the handler too, already in the first round.

abstract class Shape {
  final int size;
  Shape(this.size);
  String describe();
}

final class Circle(super.size) extends Shape {
  String describe() => 'circle $size';
}

final class Square(super.size) extends Shape {
  String describe() => 'square ${size * size}';
}

final class Line(super.size) extends Shape {
  String describe() => 'line ${size + 1}';
}

@pragma('vm:never-inline')
double check(Shape shape, double scale, int round) {
  if ((shape.size + round).isEven) throw StateError('even');
  return shape.size * scale + round;
}

@pragma('vm:never-inline')
String call(String Function() describe, List<int> garbage) =>
    '${describe()} ${garbage.length}';

void main() {
  final shapes = <Shape>[Circle(2), Square(3), Line(4), Square(5), Circle(6)];
  for (var round = 0; round < 3; round++) {
    for (final shape in shapes) {
      try {
        print(check(shape, round / 2, round).toStringAsFixed(1));
      } on StateError catch (error) {
        print(error.message);
      }
      try {
        print(call(shape.describe, List.filled(round * 1000, round)));
      } on StateError catch (error) {
        print(error.message);
      }
    }
  }
}
