// A mixin applied several times has its fields, and a superclass for its
// super calls, for each application.
// [Mixin application](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L6112-L6198)

class A {
  String get tag => 'A';
  String f() => 'A';
  int v = 9;
  set w(int x) {
    print('A.w $x');
  }
}

mixin M on A {
  int n = 1;
  late int lazy = ++n;
  late final int once;
  String f() {
    n++;
    return 'M$n(${super.f()})';
  }

  set w(int x) {
    print('M.w $n');
    super.w = x;
  }

  String Function() get up => super.f;
  String Function() get local {
    String g() => 'g${super.f()}';
    return g;
  }

  T id<T>(T x) {
    n += 10;
    return x;
  }
}

mixin N on A {
  String f() => 'N(${super.f()})';
}

class B = A with M;

class C extends B with N, M {
  String f() => 'C(${super.f()})';
}

class D extends C with M {
  int get n => super.n * 100;
}

class P<T> {
  final List<T> xs = [];
}

mixin Q<T> on P<T> {
  T? last;
  void put(T x) {
    last = x;
    xs.add(x);
  }
}

void main() {
  final c = C();
  print(c.f());
  print(c.f());
  print(c.n);
  c.w = 4;
  print(c.lazy);
  print(c.lazy);
  final d = D();
  print(d.f());
  print(d.f());
  print(d.n);
  print(d.up());
  print(d.local());
  d.w = 1;
  print(d.lazy);
  final fs = [c.up, d.up, B().up, c.local];
  for (final f in fs) print(f());
  print(d.id<int>(3));
  print(d.n);
  d.once = 4;
  print(d.once);
  try {
    d.once = 5;
  } catch (e) {
    print('late');
  }
  print(c.f == c.f);
  print(c.f == d.f);
  print(c is M && d is N);
}
