/// Texts of objects with type arguments that only show while the text of
/// another object is made.
/// [Reference](https://api.dart.dev/dart-core/Object/toString.html)
library;

class A {}

class B {}

class C {}

class D {}

class E {}

class F {}

class Box<T> {}

class Late {
  @override
  String toString() => made(3);
}

String made(int n) {
  final Object object = n > 2 ? Box<Object>() : Late();
  return Error.safeToString(object);
}

void main() {
  final all = <Object>[
    Box<String>(),
    Late(),
    StateError('a'),
    ArgumentError('b'),
    UnsupportedError('c'),
    List<int>.unmodifiable([1]),
    const [true],
    const ['a'],
    const [1],
    A(),
    B(),
    C(),
    D(),
    E(),
    F(),
  ];
  for (final object in all) {
    if (object is! List) print(Error.safeToString(object));
  }
  for (final object in all) {
    print(object);
  }
}
