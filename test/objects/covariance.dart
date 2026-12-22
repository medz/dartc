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

void main() {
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
