// Tests of types that the source already tells.
// ignore_for_file: unnecessary_type_check

mixin Counts<T> {
  int count = 1;
  late final String first = 'first $T';
  final List<T> seen = [];
  int foo() => 42;
  String type() => '$T';
  void see(T x) {
    count++;
    seen.add(x);
  }

  @override
  String toString() => '${super.toString().length > 3} $T';
}

abstract interface class Has() {
  int foo();
}

mixin class Named = Object with Counts<int>;
mixin class Generic<T> = Object with Counts<List<T>> implements Has;
mixin class Again<K, V> = Object with Generic<Map<K, V>>;
class A = Object with Named;

class B() extends Object with Again<String, int> {}

class Base() {
  int foo() => 7;
  int bar() => foo() + 1;
}

class C() extends Base with Named {
  @override
  int foo() => super.foo() + 1;
}

class D() extends Base with Generic<bool> {
  int both() => foo() + super.foo();
}

mixin On on Has {
  int twice() => foo() * 2;
}

class E() extends Object with Generic<int>, On {}

class Dyn() extends Object with Named {
  @override
  dynamic noSuchMethod(Invocation i) => 0;
}

mixin Label {
  String get label => 'label';
}

mixin class Labelled = Object with Label;

enum Color() with Labelled {
  red,
}

void main() {
  final a = A();
  a.see(3);
  print([a.foo(), a.count, a.first, a.seen, a.type(), a]);
  final b = B();
  b.see([
    {'a': 1},
  ]);
  print([
    b.foo(),
    b.count,
    b.first,
    b.seen,
    b.type(),
    b is Has,
    b is Counts<List<Map<String, int>>>,
    b is Counts<List<Map<String, String>>>,
    b is Generic<Map<String, int>>,
    b is Again<String, int>,
  ]);
  print([C().foo(), C().bar(), D().foo(), D().both(), D().bar()]);
  print([
    E().twice(),
    Color.red.label,
    Color.red is Label,
    Color.red is Labelled,
  ]);
  Counts<Object> c = A();
  try {
    c.see('x');
    print('none');
  } on TypeError {
    print('TypeError');
  }
}
