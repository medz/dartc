// The type arguments of a call are the only types that this program has as
// objects, and it takes them for objects of any kind.
// [Invocations](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L3610-L3632)

class N {
  dynamic noSuchMethod(Invocation i) {
    print(i.typeArguments);
    return i.positionalArguments[0];
  }
}

abstract class I {
  T id<T>(T t, {int k = 3});
}

class F extends N implements I {}

void main() {
  I i = F();
  print(i.id<int>(4));
}
