// A generic function is an object too, and type arguments make a non-generic
// one from it. Equal instances of a method or a local function are equal.
// [Function instantiation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13725-L13760)

class A {
  static bool isA<T>(Object? o) => o is T;
  static void run<T>(Object? o) {
    check(isA<T>, o);
  }

  static void check(bool Function(Object?) f, Object? o) => print(f(o));
  T me<T>(T x) => x;
  void go() {
    int Function(int) f = me;
    print(f(3));
    print((me<String>)('x'));
    var g = me;
    print(g<int>(4));
  }
}

T top<T>(T x) => x;
void main() {
  A.run<int>(3);
  A.run<String>(3);
  A().go();
  var t = top;
  print(t<int>(3));
  print(t('s'));
  int Function(int) q = top;
  print(q(5));
  var a = A();
  T Function<T>(T) h = a.me;
  print(h<int>(8));
  print((h<String>)("ss"));
  gen(top);
  gen(a.me);
  T loc<T>(T x) {
    print("loc");
    return x;
  }

  gen(loc);
  print(a.me<int> == a.me<int>);
  print(top<int> == top<int>);
  final same = loc;
  print('${same<int> == loc<int>} ${same<int>.hashCode == loc<int>.hashCode}');
  // Where inference leaves the element open, the literal gives any iterable.
  // https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/inference.md#L356-L357
  print(first((x) => x));
}

Object? first<T>(Iterable<T> Function(dynamic) f) {
  print(f is Iterable<int> Function(Object?));
  return f([6]).first;
}

void gen(T Function<T>(T) f) {
  print(f<int>(1));
  String Function(String) s = f;
  print(s("s"));
}
