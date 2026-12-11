// Objects that the existing compiler makes cross into functions that pub/
// builds, and come back. The two read fields at the same offsets and tell
// classes apart by the same tags, also in objects that are old and hashed,
// whose headers hold more than their class. Functions that would read an
// enum as one of pub/'s classes, or store a reference that the existing
// collector must remember, stay with the existing compiler.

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

abstract class Tone() {
  int level();
}

final class Loud() implements Tone {
  @override
  int level() => 3;
}

enum Quiet() implements Tone {
  low;

  @override
  int level() => 1;
}

final class Box(final Tone tone);

final class Link(final int value) {
  Link? next;
}

int area(Shape s) => s.area();

int side(Square s) => s.side;

Shape larger(Shape a, Shape b) => area(a) < area(b) ? b : a;

int level(Box b) => b.tone.level();

int link(Link a, Link b) {
  a.next = b;
  return a.value;
}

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
    sum += level(Box(i % 3 == 0 ? Quiet.low : Loud()));
    final from = Link(i);
    sum += link(from, Link(i + 1)) + from.next!.value;
  }
  print(sum);
}
