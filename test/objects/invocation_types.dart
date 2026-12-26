// The type arguments of a call are the only types that this program has as
// objects, and it takes them for objects of any kind.
// [Invocations](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L3612-L3634)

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
