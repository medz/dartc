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

void main() {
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
