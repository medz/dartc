// A call that no static type checks finds its member when it runs. What a
// class only promises goes to its noSuchMethod.
// [Lookup](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L14605-L14631)
// [Forwarders](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L3601-L3645)

class P {
  int x = 1;
  int get g => x * 2;
  int f(int a, {int b = 5}) => a * b + x;
  Function get h =>
      (int q) => q + 1;
  operator +(Object o) => 'plus $o';
  operator [](int i) => i * 10;
  void operator []=(int i, int v) {
    x = i + v;
  }

  bool operator ==(Object o) => o is P;
  int get hashCode => 7;
}

class C {
  int call(int a) => a + 100;
}

class H {
  C get c => C();
}

class N {
  dynamic noSuchMethod(Invocation i) {
    print(i.isMethod);
    print(i.isGetter);
    print(i.isSetter);
    print(i.positionalArguments.length);
    return 'none';
  }
}

abstract class I {
  int area(int s, [int t]);
  String get label;
  void set v(int x);
  T id<T>(T t);
}

class F implements I {
  int n = 0;
  dynamic noSuchMethod(Invocation i) {
    n++;
    if (i.isMethod) return i.positionalArguments.length + 5;
    if (i.isGetter) return 'label';
    return null;
  }
}

class G {
  T id<T extends num>(T x) => x;
  Type ty<T>() => T;
}

void main() {
  _records();
  dynamic d = P();
  print(d.x);
  print(d.g);
  print(d.f(3));
  print(d.f(3, b: 2));
  print(d.h(4));
  print(d + 1);
  print(d[4]);
  d[1] = 9;
  print(d.x);
  d.x = 77;
  print(d.x);
  print(d == P());
  print(d.hashCode);
  dynamic h = H();
  print(h.c(1));
  dynamic c = C();
  print(c(2));
  print(c.call(3));
  dynamic n = N();
  print(n.foo);
  print(n.bar(1, 2));
  n.baz = 3;
  print(n + 1);
  I i = F();
  print(i.area(4));
  print(i.label);
  i.v = 3;
  print(i.id<int>(6));
  try {
    d.nope;
  } on NoSuchMethodError {
    print('NSM');
  }
  try {
    d.f('x');
  } on TypeError {
    print('TE');
  }
  try {
    d.f();
  } on NoSuchMethodError {
    print('NSM2');
  }
  try {
    d.x = 'q';
  } on TypeError {
    print('TE2');
  }
  dynamic z;
  try {
    z.foo();
  } on NoSuchMethodError {
    print('NSM3');
  }
  print(z.toString());
  print(z == null);
  dynamic s = 'abc';
  print(s.substring(1));
  print(s.contains('b'));
  dynamic v = 3.7;
  print(v.floor());
  print(v.toInt() & 1);
  print(v.compareTo(3));
  _maybeNumbers(3, null);
}

void _records() {
  Object? r = (1, a: 'x');
  print(r.hashCode == (1, a: 'x').hashCode);
  print(r);
  dynamic d = r;
  print(d.$1);
  print(d.a);
  try {
    d.b;
  } on NoSuchMethodError {
    print('NSM');
  }
  dynamic g = G();
  print(g.id(4));
  print(g.id<int>(5));
  print(g.ty());
  print(g.ty<String>());
  try {
    g.id<int, int>(5);
  } on NoSuchMethodError {
    print('NSM');
  }
  print(d.hashCode == r.hashCode);
  _otherTypeArguments();
}

class _Plain() {
  String m() => 'plain';
}

class _First() extends _Plain;

class _Second() extends _Plain;

class _Generic() {
  String m<T, U>() => '$T $U';
}

class _Handling() extends _Plain {
  @override
  Object? noSuchMethod(Invocation i) => '${i.memberName} ${i.typeArguments}';
}

/// Classes that inherit one method, which takes no type arguments.
void _otherTypeArguments() {
  final all = <dynamic>[_First(), _Second(), _Generic(), _Handling()];
  for (final o in all) {
    try {
      print(o.m<int, String>());
    } on NoSuchMethodError {
      print('NSM');
    }
  }
}

void _maybeNumbers(int? some, int? none) {
  dynamic a = some, b = none;
  print('${a + a} ${a * 2} ${a < a}');
  for (final wrong in [() => b + 1, () => a + b, () => a as double]) {
    try {
      wrong();
    } on NoSuchMethodError {
      print('NSM');
    } on TypeError {
      print('TE');
    }
  }
}
