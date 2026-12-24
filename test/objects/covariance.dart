// A write through a covariant type checks the value against the type argument
// of the object, before any effect.
// [Binding actuals](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13330-L13369)

class Animal {
  final int n;
  Animal(this.n);
}

class Cat extends Animal {
  Cat(super.n);
}

class Dog extends Animal {
  Dog(super.n);
}

class Box<T> {
  T value;
  Box(this.value);
  void set(T v) {
    value = v;
  }

  void take(Box<T> other) {
    value = other.value;
  }
}

void put(Box<Animal> b, Animal a) {
  b.value = a;
}

/// The call [checks its arguments](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13353-L13369) before the list looks at the
/// index, so a refused write leaves the list as it was.
void widened(List<num> values, num value) {
  for (final write in [
    () => values.add(value),
    () => values[0] = value,
    () => values[9] = value,
    () => values.insert(0, value),
  ]) {
    try {
      write();
      print('$values');
    } on TypeError {
      print('refused $values');
    } on RangeError {
      print('range $values');
    }
  }
}

// The type arguments below are each the only one of the program that is
// narrower than what the write goes through, and each gets there in its own way.
class A {}

class A1 extends A {}

class B {}

class B1 extends B {}

class C {}

class C1 extends C {}

class D {}

class D1 extends D {}

class E {}

class F {}

class Named extends Box<B1> {
  Named() : super(B1());
}

abstract class Maker {
  Object make<T>(T value);
}

class Boxes implements Maker {
  Object make<T>(T value) => Box<T>(value);
}

class Lists implements Maker {
  Object make<T>(T value) => [value];
}

Box<T> boxed<T>(T value) => Box(value);
Box<Object?> optional<T>(T value) => Box<T?>(value);

bool refuses(void Function() write) {
  try {
    write();
    return false;
  } on TypeError {
    return true;
  }
}

void hidden(List<Maker> makers) {
  final narrow = boxed(A1());
  Box<A> a = narrow;
  Box<B> b = Named();
  final made = [for (final m in makers) m.make<C1>(C1())];
  final c = made.first as Box<C>, cs = made.last as List<C>;
  final Box<D1> Function(D1) tearOff = boxed;
  Box<D> d = tearOff(D1());
  Box<E?> e = Box<E>(E());
  List<F> f = <Never>[];
  final o = optional(F());
  Comparable<Object> text = 'a';
  print([
    refuses(() => a.set(A())),
    refuses(() => b.value = B()),
    refuses(() => c.set(C())),
    refuses(() => cs.addAll([C()])),
    refuses(() => d.set(D())),
    refuses(() => e.set(null)),
    refuses(() => f.add(F())),
    refuses(() => o.set(E())),
    refuses(() => text.compareTo(1)),
  ]);
  a.set(A1());
  o.set(null);
  print([a.value is A1, o.value, f.length, cs.length]);
  // Two objects of a class can have different type arguments.
  final wide = [C()], other = Box(C());
  print([refuses(() => cs.addAll(wide)), refuses(() => c.take(other))]);
}

void main() {
  hidden([Boxes(), Lists()]);
  final ints = [1];
  widened(ints, 2);
  widened(ints, 1.5);
  widened(<num>[1], 1.5);
  print(ints);
  final c = Box<Cat>(Cat(1));
  put(c, Cat(2));
  print(c.value.n);
  put(Box<Animal>(Cat(3)), Dog(4));
  try {
    put(c, Dog(5));
  } on TypeError {
    print('refused ${c.value.n}');
  }
  Box<Object> o = Box<int>(3);
  try {
    o.set('x');
  } on TypeError {
    print('type error');
  }
  o.set(9);
  print(o.value);
}
