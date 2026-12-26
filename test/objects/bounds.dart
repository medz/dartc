// A type argument is checked against the bound that the receiver has, which
// can be narrower than its static type says.
// [Binding actuals](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13319-L13371)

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
