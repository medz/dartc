class Visitor<R> {
  R visit(Object o) => throw 0;
}

class Named extends Visitor<String> {
  @override
  String visit(Object o) => 'named $o';
}

abstract class Shape {
  R accept<R>(Visitor<R> v);
  void keep<S>(Iterable<S> items);
}

class Square extends Shape {
  @override
  R accept<R>(Visitor<R> v) => v.visit(this);
  @override
  void keep<S>(covariant List<S> items) => print(items.length);
  @override
  String toString() => 'square';
}

class Holder<T> {
  void put<S>(S s, T t) => print('$s $t');
}

class IntHolder extends Holder<int> {
  @override
  void put<S>(S s, int t) => print('$s ${t + 1}');
}

void go(void Function() f) {
  try {
    f();
  } on TypeError {
    print('T');
  }
}

void main() {
  final Shape s = Square();
  print(s.accept<String>(Named())); // expect: named square
  print(s.accept<Object>(Named())); // expect: named square
  go(() => s.keep([1, 2])); // expect: 2
  go(() => s.keep({1, 2})); // expect: T
  Holder<num> h = IntHolder();
  go(() => h.put<String>('a', 1)); // expect: a 2
  go(() => h.put<String>('a', 1.5)); // expect: T
}
