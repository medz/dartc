// A list of T? takes null and whatever has the type T. A list has the type of
// its elements for as long as it lives, so one that is seen as a list of a
// supertype still refuses what is not in its own.
// https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/subtyping.md#L159-L166

class Shape() {
  String toString() => 'shape';
}

class Square() extends Shape {
  String toString() => 'square';
}

class Box<T>(final T content) {
  String toString() => 'box of $content';
}

class Crate<T>(super.content) extends Box<T>;

List<T?> room<T>() => List<T?>.filled(3, null);

void put(List<Object?> list, Object? value) {
  try {
    list[1] = value;
    print(list);
  } on TypeError {
    print('$value is refused');
  }
}

void main() {
  final values = <Object?>[
    null,
    1,
    1.5,
    'text',
    Shape(),
    Square(),
    Box(1),
    Box('text'),
    Crate(2),
    Crate('text'),
    Box<int?>(null),
    (1, null),
    [1],
  ];
  final lists = <List<Object?>>[
    room<int>(),
    room<num>(),
    room<String>(),
    room<Shape>(),
    room<Square>(),
    room<Box<int>>(),
    room<Box<Object>>(),
    room<(int, Object?)>(),
    room<List<int>>(),
    room<Object>(),
    List<Shape>.filled(2, Shape()),
    List<Box<int>>.filled(2, Box(0)),
  ];
  for (final list in lists) {
    for (final value in values) {
      put(list, value);
    }
  }
}
