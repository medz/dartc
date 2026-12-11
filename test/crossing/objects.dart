// Objects that the existing compiler makes cross into functions that pub/
// builds, and come back. The two read fields at the same offsets and tell
// classes apart by the same tags, also in objects that are old and hashed,
// whose headers hold more than their class.

abstract class Shape() {
  int area();
}

final class Rect(final int w, final int h) extends Shape {
  @override
  int area() => w * h;
}

final class Square(final int side) extends Shape {
  @override
  int area() => side * side;
}

final class Node(final int value, final Node? next);

int area(Shape s) => s.area();

int side(Square s) => s.side;

Shape larger(Shape a, Shape b) => area(a) < area(b) ? b : a;

int second(Node n) {
  final next = n.next;
  return next == null ? -1 : next.value;
}

void main() {
  final kept = Rect(5, 7);
  var sum = kept.hashCode == kept.hashCode ? 0 : 1;
  Node? list;
  for (var i = 0; i < 20000; i++) {
    final Shape shape = i.isEven ? Rect(i % 50, 3) : Square(i % 40);
    sum += area(shape);
    if (shape is Square) sum += side(shape);
    sum += area(larger(shape, Rect(2, i % 60)));
    sum += area(larger(kept, shape));
    list = Node(i, i % 100 == 0 ? null : list);
    sum += second(list);
  }
  print(sum);
}
