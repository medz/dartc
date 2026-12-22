// A type is a value, equal to every other one with the same normal form.
// [Type objects](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L21377-L21381)

class A<T> {
  Type get t => T;
}

class B extends A<int> {
  String toString() => 'B!';
}

enum E { x }

Type of<T>() => T;
void main() {
  print(int);
  print(A<String>().t);
  print(of<List<int?>>());
  print(A<int>().t == int);
  print(of<A<String>>() == A<String>().runtimeType);
  print(B().runtimeType);
  print(1.runtimeType);
  Object o = 'x';
  print(o.runtimeType);
  o = B();
  print(o.runtimeType == B);
  o = E.x;
  print(o.runtimeType);
  print(o);
  dynamic d = B();
  print(d.t);
  print(d.toString());
  print(d.hashCode == d.hashCode);
  d = 5;
  print(d + 3);
  print(d < 7.5);
  print(d.isEven);
  print(-d);
  d = 'abc';
  print(d.length);
  print(d + 'e');
  print(d[1]);
  print(d == 'abc');
  print(int == double);
  print((int).hashCode == of<int>().hashCode);
  const Type k = String;
  print(k);
  print(of<FutureOr2<int>>());
  print(null.runtimeType);
  // A class that the libraries keep to themselves shows what it implements.
  final fixed = [2].toList(growable: false);
  print([1].runtimeType == fixed.runtimeType);
  print(([1].runtimeType, {1: 'a'}.runtimeType, RegExp('a').runtimeType));
  print({1}.map((e) => '$e').runtimeType);
}

typedef FutureOr2<T> = (T, {String s});
