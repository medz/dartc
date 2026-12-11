// Objects that outlive the call creating them: lists linked through
// nullable fields, objects returned through overridden methods and
// constructor tear-offs, objects held only by a dynamic parameter or a
// method tear-off, and a reference defined on one branch of a nested
// conditional. Lists larger than the young generation are given back while
// a list made before them stays reachable. An old object that a reference
// is stored into still dispatches on its own class.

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

abstract class Holder() {
  int kind();
}

final class First() extends Holder {
  Node? held;
  @override
  int kind() => 1;
}

final class Second() extends Holder {
  Node? held;
  @override
  int kind() => 2;
}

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

Point made(int n) {
  final f = Point.new;
  return f(n, n);
}

int same(dynamic held) => identical(held, build(1)) ? 1 : 0;

int torn(int Function() area, int n) => sum(build(n)) + area();

int nested(int a, int b) {
  if (a < 5) {
    final first = build(a);
    if (b < 3) return sum(first) + sum(build(b));
    return sum(first);
  } else {
    return sum(build(b));
  }
}

int tearOff(Shape s) => torn(s.area, 3);

// Building the list can collect, which makes the holder old before the store.
int kinds(int n) {
  final first = First(), second = Second();
  first.held = build(n);
  second.held = build(n);
  final Holder a = n < 0 ? second : first, b = n < 0 ? first : second;
  return a.kind() * 10 + b.kind() + sum(first.held) + sum(second.held);
}

int more(int n) =>
    made(n).y +
    same(build(2)) +
    tearOff(n < 5 ? Square(n) : Rect(n, 1)) +
    nested(n < 150 ? 3 : 7, n < 100 ? 1 : 4);

// The first list stays reachable from this frame while the others are built.
// Points come last, so a young node lost from an old one would read as one.
int repeat(int times) {
  final kept = build(100);
  final rest = times == 0
      ? 0
      : sum(build(50)) +
            areas(times < 20 ? Square(times) : Rect(times, 2), 10) +
            more(times) +
            repeat(times - 1) +
            points(10);
  return sum(kept) + rest;
}

// Each list outgrows the young generation, so collections run before what
// it allocated is given back.
int given(Node? kept, int times) =>
    times == 0 ? sum(kept) : sum(build(4000)) + given(kept, times - 1);

void main() {
  print(repeat(300) + given(build(2000), 6) + kinds(3));
}
