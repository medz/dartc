// Classes that a program only makes behind dynamic and generic calls are
// instances of a generic type by the type arguments that they hold too.
// [Type test](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L17790-L17830)

class Box<T> {}

class Late<T> extends Box<T> {}

class Later<A, T> extends Late<T> {}

class Deep<T> implements Box<T> {
  final dynamic next;
  Deep(this.next);
}

class First {
  Object make(dynamic then, int i) => then.make(i);
}

class Second {
  Object make(int i) => i.isEven ? wrap<int>(i) : wrap<String>('$i');
}

Object wrap<T>(T value) {
  final dynamic inner = Third();
  return inner.build<T>(value);
}

class Third {
  Object build<T>(T value) =>
      value is int ? Later<List<T>, T>() : Deep<T>(Late<T>());
}

bool test(dynamic value) => value is Box<int>;
bool testText(dynamic value) => value is Box<String>;

void main(List<String> args) {
  final List<dynamic> values = [Box<int>(), Box<String>()];
  final dynamic first = First(), second = Second();
  for (var i = 0; i < 2; i++) {
    final made = first.make(second, i);
    values.add(made);
    if (made is Deep) values.add(made.next);
  }
  print(values.map((v) => test(v) ? 1 : 0).join());
  print(values.map((v) => testText(v) ? 1 : 0).join());
}
