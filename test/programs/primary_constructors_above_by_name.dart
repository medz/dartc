/// Super parameters of primary constructors whose body names the constructor
/// above.
/// [Primary constructors](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.13/primary-constructors/feature-specification.md#L142-L160)
library;

abstract base class Number.of(
  final double _value, [
  final (Number, Number)? parts,
]) {
  double get value => _value;
}

final class Plain(super.value, [super.parts]) extends Number {
  this : super.of();
}

final class Unit(super.value, final String unit, [super.parts]) extends Number {
  this : assert(unit != ''), super.of();
}

class Named.at({required final int x, final int y = 4});

class Point({required super.x, super.y}) extends Named {
  this : super.at();
}

void main() {
  final plain = Plain(2), unit = Unit(3, 'px', (plain, plain));
  print('${plain.value} ${plain.parts} ${unit.value} ${unit.unit}');
  print(unit.parts?.$1.value);
  print('${Point(x: 1).y} ${Point(x: 1, y: 2).y}');
}
