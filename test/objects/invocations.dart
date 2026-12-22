// An Invocation is an object that its handler can keep. A symbol equals the
// one of the same name, unless the name is private.
// [Invocations](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L3610-L3632)
// [Symbols](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9780-L9890)

class N {
  dynamic noSuchMethod(Invocation i) {
    print(i.memberName);
    print('${i.isMethod} ${i.isGetter} ${i.isSetter} ${i.isAccessor}');
    print(i.positionalArguments);
    print(i.typeArguments);
    return i;
  }
}

abstract class I {
  T id<T>(T t, {int k = 3});
}

class F extends N implements I {
  noSuchMethod(Invocation i) {
    super.noSuchMethod(i);
    return i.positionalArguments[0];
  }
}

void main() {
  dynamic n = N();
  Object? kept = n.foo(1, 'x', b: 2.5, a: n);
  print(kept is Invocation);
  n.bar = 3;
  n.baz;
  I i = F();
  print(i.id<int>(4));
  print(#foo == Symbol('foo'));
  print(identical(#foo, const Symbol('foo')));
  print(#_a == Symbol('_a'));
  print(#_a == #_a);
  print(#+);
  print(#a.b);
  const s = #qq;
  print(s);
  print(s.hashCode == #qq.hashCode);
  try {
    n = 1;
    n.foo(2);
  } on NoSuchMethodError catch (e) {
    print('nsm');
  }
}
