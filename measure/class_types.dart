// Counts the types of objects of a dozen generic classes, which a program with
// few classes tells by comparisons or by a small table.
sealed class Box<T>(final int weight) {
  bool holds(Object? value) => value is T;
}

final class Red<T>() extends Box<T> {
  this : super(1);
}

final class Orange<T>() extends Box<List<T>> {
  this : super(2);
}

final class Yellow<T>() extends Box<T> {
  this : super(3);
}

final class Green<T>() extends Box<T> {
  this : super(4);
}

final class Cyan<T>() extends Box<List<T>> {
  this : super(5);
}

final class Blue<T>() extends Box<T> {
  this : super(6);
}

final class Violet<T>() extends Box<T> {
  this : super(7);
}

final class Pink<T>() extends Box<List<T>> {
  this : super(8);
}

final class Brown<T>() extends Box<T> {
  this : super(9);
}

final class Grey<T>() extends Box<T> {
  this : super(10);
}

final class White<T>() extends Box<List<T>> {
  this : super(11);
}

final class Black<T>() extends Box<T> {
  this : super(12);
}

List<Box<Object?>> _boxes<T>() => [
  Red<T>(),
  Orange<T>(),
  Yellow<T>(),
  Green<T>(),
  Cyan<T>(),
  Blue<T>(),
  Violet<T>(),
  Pink<T>(),
  Brown<T>(),
  Grey<T>(),
  White<T>(),
  Black<T>(),
];

void main() {
  final boxes = [..._boxes<int>(), ..._boxes<Duration>()];
  var seed = 12345, sum = 0;
  for (var i = 0; i < 1000000; i++) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    final box = boxes[(seed >> 8) % boxes.length];
    if (box.runtimeType == Green<int>) sum += box.weight;
    if (box.holds(i)) sum++;
  }
  print(sum);
}
