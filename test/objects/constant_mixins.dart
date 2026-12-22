// A constant object of a mixin application gets the arguments that its
// constructor passes on, by position and by name. A field of any type keeps
// the number or the boolean it was given.
// [Mixin application](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L6112-L6198)

class A {
  final bool a;
  final num b;
  final String c;
  const A(this.a, {this.b = 3.14, required this.c});
  const A.o([this.a = true, this.b = 1]) : c = 'o';
}

class Any {
  final Object? value;
  const Any(this.value);
}

mixin M {}

mixin N {}

class MA = A with M;

class MB extends A with M, N {
  final int d;
  const MB(this.d, {super.b, required super.c}) : super(true);
}

class MC<T> = MA with N;
void main() {
  const m = MA(false, c: 'x');
  print('${m.a} ${m.b} ${m.c}');
  const n = MA(true, c: 'y', b: 2);
  print('${n.a} ${n.b} ${n.c}');
  const o = MA.o();
  print('${o.a} ${o.b} ${o.c}');
  const p = MB(4, c: 'z', b: 9);
  print('${p.a} ${p.b} ${p.c} ${p.d}');
  const q = MC<int>(true, c: 'q');
  print('${q.b} ${q.c} ${q is MC<int>}');
  print(identical(q, const MC<int>(true, b: 3.14, c: 'q')));
  print('${const Any(2).value} ${const Any(false).value}');
  final r = MA(false, c: 'dyn', b: 5);
  print('${r.a} ${r.b} ${r.c}');
}
