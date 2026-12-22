// A type argument is checked against the bound that the receiver has, which
// can be narrower than its static type says.
// [Binding actuals](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13317-L13369)

class C<T extends num> {
  X foo<X extends T>(X x) => x;
  X bar<X extends List<T>>() => [] as X;
}

class D extends C<int> {
  X foo<X extends int>(X x) => x;
}

void main() {
  C<num> c = C<int>();
  final C<num> d = D();
  try {
    print(c.foo<num>(1));
  } on TypeError {
    print('TE');
  }
  try {
    print(c.foo<int>(1));
  } on TypeError {
    print('TE');
  }
  try {
    print(d.foo<num>(1));
  } on TypeError {
    print('TE');
  }
  try {
    print(c.foo(1.5));
  } on TypeError {
    print('TE');
  }
  try {
    num Function(num) f = c.foo;
    print(f(1));
  } on TypeError {
    print('TE');
  }
  try {
    X Function<X extends num>(X) f = c.foo;
    print(f(1));
  } on TypeError {
    print('TE');
  }
}
