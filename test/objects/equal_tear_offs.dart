// Two tear-offs of a method are equal if and only if they come from the same
// object, whatever its class is.
// [Instance methods](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15313-L15324)

T f<T>(T t) => t;
int g(int x) => x;

class A {
  int m() => 3;
}

void main() {
  var v = f<int>;
  print(v.toString == f<int>.toString);
  print(v.hashCode == f<int>.hashCode);
  print(v.runtimeType == f<int>.runtimeType);
  print(v.call == f<int>.call);
  print(g.toString == g.toString);
  print(identical(v, f<int>));
  print(g.call == g);
  final a = A();
  print(a.m == a.m);
  print(a.m.toString == a.m.toString);
  final h = a.m;
  print(h.toString == h.toString);
  print(3.toString == 3.toString);
  print('a'.toString == 'a'.toString);
  more(3, "s");
}

bool eq(Object? a, Object? b) => a == b;
void more(int n, String s) {
  print(
    '${n.toString == 3.toString} ${n.toString == 4.toString} ${s.compareTo == s.compareTo} ${n.compareTo == n.compareTo}',
  );
  print(
    '${eq(n.toString, 3.toString)} ${eq(n.toString, n.toStringAsFixed)} ${{n.toString, 3.toString, s.toString}.length} ${n.toString.hashCode == 3.toString.hashCode}',
  );
  print('${eq(1.5.toString, 1.5.toString)} ${eq(1.toString, 1.0.toString)}');
}
