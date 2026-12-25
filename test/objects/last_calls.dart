// A function can end with a call of one that only a value or a class names.
// Nothing of its frame is left then, whatever the callee does: it throws,
// allocates, reads the trace or takes more words than there are registers.

abstract class Shape {
  num get size;
  String named(String prefix, List<int> parts, int last);
}

class Square extends Shape {
  final int side;
  Square(this.side);
  num get size => side * side;
  String named(String prefix, List<int> parts, int last) =>
      '$prefix square ${[...parts, last]}';
}

class Circle extends Shape {
  final double radius;
  Circle(this.radius);
  num get size => 3 * radius * radius;
  String named(String prefix, List<int> parts, int last) =>
      '$prefix circle ${[last, ...parts]}';
}

class Broken extends Shape {
  num get size => throw StateError('no size');
  String named(String prefix, List<int> parts, int last) =>
      throw StateError(prefix);
}

num sizeOf(Shape shape) => shape.size;

/// The words that last beyond the first calls are in registers that the frame
/// has to give back before the last one.
String describe(Shape shape, String prefix, int from) {
  final parts = <int>[];
  for (var i = from; i < from + 3; i++) {
    parts.add(sizeOf(shape).round() + i);
  }
  final last = parts.reduce((a, b) => a + b);
  return shape.named(prefix + from.toString(), parts, last);
}

(int, String) apply((int, String) Function(int, String) f, int n, String s) =>
    f(n + 1, s);

int spread(
  int Function(int, int, int, int, int, int, int, int, int, int) f,
  int n,
) => f(n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7, n + 8, n + 9);

double half(double Function(double) f, double x) => f(x / 2);

int down(int Function(int Function(int), int) step, int n) =>
    n == 0 ? 0 : step((m) => down(step, m), n - 1);

StackTrace? traceOf(void Function() run) {
  try {
    run();
  } on StateError catch (error, trace) {
    print(error.message);
    return trace;
  }
  return null;
}

void main() {
  final shapes = [Square(3), Circle(1.5), Broken()];
  for (final shape in shapes) {
    try {
      print(describe(shape, 'a', 4));
    } on StateError catch (error) {
      print(error.message);
    } finally {
      print('done');
    }
  }
  print(apply((n, s) => (n * 2, '$s$n'), 20, 'n'));
  print(
    spread(
      (a, b, c, d, e, f, g, h, i, j) =>
          a + 2 * b + 3 * c + 4 * d + 5 * e + 6 * f + 7 * g + 8 * h + 9 * i - j,
      1,
    ),
  );
  print(half((x) => x * x, 3));
  print(down((next, m) => next(m), 1000));

  final trace = traceOf(() => shapes.last.named('traced', const [], 0));
  final lines = '$trace'.split('\n');
  print(lines.first.startsWith('#0'));
  print(lines.any((line) => line.contains('main')));
}
