// A mixin application is a class between the superclass and the class that
// names it. Its members come before those of the superclass, and it forwards
// to the constructors of that.
// [Mixin application](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L6112-L6198)

int log(int n) {
  print('init $n');
  return n;
}

class S {
  final int a = log(1);
  final int s;
  S(this.s, {int k = 3}) {
    print('S body $s $k');
  }
  String who() => 'S';
  int f(int x) => x + 1;
}

mixin M on S {
  final int m = log(2);
  int count = 0;
  @override
  String who() => 'M(${super.who()})';
  void hit() {
    count++;
  }

  @override
  int f(int x) => super.f(x) * 2;
}

mixin N<T> {
  T? last;
  void keep(T x) {
    last = x;
  }

  String who() => 'N';
  T? get kept => last;
}

mixin class K {
  int k = 5;
  int kk() => k * 2;
}

class A extends S with M {
  A(super.s) {
    print('A body');
  }
  @override
  String who() => 'A(${super.who()})';
}

class B = S with M, K;

class C extends S with N<int>, M {
  final int own = log(3);
  C(int x) : super(x, k: 9);
}

class D with N<String> implements Comparable<D> {
  @override
  int compareTo(D o) => 0;
}

abstract mixin class Q {
  int q();
  int twice() => q() * 2;
}

class R with Q {
  final int n;
  R(this.n);
  @override
  int q() => n;
}

class W extends Q {
  @override
  int q() => 21;
}

void main() {
  // The program has no enum, so this never runs.
  for (final value in <Enum>[]) {
    print(value.name);
  }
  final a = A(4);
  print(a.who());
  a.hit();
  a.hit();
  print(a.count);
  print(a.f(10));
  final b = B(6, k: 8);
  print(b.who());
  print(b.kk());
  b.k = 7;
  print(b.kk());
  final c = C(5);
  c.keep(12);
  print(c.kept ?? -1);
  print(c.who());
  print(c.f(1));
  final d = D();
  d.keep('x');
  print(d.kept ?? 'none');
  print(d.who());
  M m = a;
  print(m.who());
  m = c;
  print(m.who());
  print(m.f(2));
  print(R(4).twice());
  Q q = W();
  print(q.twice());
  q = R(1);
  print(q.twice());
  Object o = c;
  print(o is N<int>);
  print(o is N<String>);
  print(o is M);
  print(o is K);
  print(o is N<num>);
}
