import 'common.dart';
import 'shapes.dart';

export 'common.dart' show origin;

class Square(final int side) implements Shape {
  @override
  int get area => side * side;

  @override
  String toString() => 'square $side';
}

/// Only the module has these records, whose fields the start takes apart.
Object corner(int n) => n == 0 ? const ('origin', 0) : ('corner', n / 2);

Shape square(int side) =>
    side < 0 ? throw ArgumentError('No square of $side') : Square(side);

String describe(List<Shape> shapes) =>
    shapes.map((shape) => framed('$shape', shape.area.toInt())).join(' ');

void fail(int depth, void Function() last) {
  if (depth == 0) return last();
  fail(depth - 1, last);
  print('This is not reached');
}

int _mix(int seed, int count) {
  var x = seed;
  for (var i = 0; i < count; i++) {
    x = (x ^ (x << 13)) + i;
    x ^= x >>> 7;
  }
  return x;
}

/// Two parts that do not depend on each other.
int mixed(int count) {
  final a = _mix(1, count), b = _mix(2, count);
  return a ^ b;
}
