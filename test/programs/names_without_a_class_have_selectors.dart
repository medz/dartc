class Point {
  final int x;
  final Point? next;

  const Point(this.x, [this.next]);
  const Point.twice(int x) : this(x * 2);

  static Point? get origin => const Point(0);

  Point? moved() => Point(x + 1);
}

class Holder {
  final Holder? inner;

  const Holder([this.inner]);
  const Holder.of(this.inner);
}

void main() {
  Point point = .origin!.moved()!;
  print(point.x);
  point = const .twice(4).moved()!;
  print(point.x);
  const holder = Holder();
  print(holder == const .of(holder).inner);
}
