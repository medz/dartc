// What a small tool takes from the libraries: classes, maps, texts and a
// stream. tool/gate.dart measures its build, so a change here changes what the
// gate compares.
import 'dart:async';

sealed class Shape() {
  num get area;
}

final class Square(final num side) extends Shape {
  @override
  num get area => side * side;
}

final class Circle(final num radius) extends Shape {
  @override
  num get area => 3 * radius * radius;
}

Stream<Shape> _shapes(int count) async* {
  for (var i = 1; i <= count; i++) {
    yield i.isEven ? Square(i) : Circle(i);
  }
}

Future<void> main() async {
  final areas = <String, num>{};
  await for (final shape in _shapes(200)) {
    final name = switch (shape) {
      Square() => 'squares',
      Circle() => 'circles',
    };
    areas[name] = (areas[name] ?? 0) + shape.area;
  }
  final report = StringBuffer();
  for (final MapEntry(:key, :value) in areas.entries) {
    report.writeln('$key: $value');
  }
  print(report);
}
