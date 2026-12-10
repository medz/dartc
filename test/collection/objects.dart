// Objects that outlive the call creating them: lists linked through
// nullable fields, objects returned through overridden methods, and an
// object without references that escapes by being returned.

abstract class Shape() {
  int area();
  Shape grow(int by);
}

final class Square(final int side) extends Shape {
  @override
  int area() => side * side;
  @override
  Shape grow(int by) => Square(side + by);
}

final class Rect(final int w, final int h) extends Shape {
  @override
  int area() => w * h;
  @override
  Shape grow(int by) => Rect(w + by, h + by);
}

final class Point(final int x, final int y);

final class Node(final int value) {
  Node? next;
}

Point offset(Point p, int d) => Point(p.x + d, p.y + d);

Node? build(int n) {
  if (n == 0) return null;
  final node = Node(n);
  node.next = build(n - 1);
  return node;
}

int sum(Node? list) => list == null ? 0 : list.value + sum(list.next);

int areas(Shape s, int steps) =>
    steps == 0 ? s.area() : s.area() + areas(s.grow(1), steps - 1);

int points(int n) => n == 0 ? 0 : offset(Point(n, n), 3).x + points(n - 1);

// The first list stays reachable from this frame while the others are built.
int repeat(int times) {
  final kept = build(100);
  final rest = times == 0
      ? 0
      : sum(build(50)) +
            areas(times < 20 ? Square(times) : Rect(times, 2), 10) +
            points(10) +
            repeat(times - 1);
  return sum(kept) + rest;
}

void main() {
  print(repeat(300));
}
