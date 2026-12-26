// Functions without a body: a forwarder tells noSuchMethod, a redirecting
// factory checks its arguments, and an external function throws.
// [Forwarders](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L3601-L3645)
// [Redirecting factories](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L4740-L4753)
// [External functions](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L2819-L2823)

class N {
  int m(int a, [String? s]);
  int get g;
  noSuchMethod(Invocation i) => i.isMethod ? i.positionalArguments.length : 9;
}

class Sub extends N {
  int m(int a, [String? s]) => super.m(a, s) + 10;
}

class F {
  final int v;
  F(this.v);
  factory F.r(int v) = G;
  external F.ext();
  external int e();
}

class G extends F {
  G(num v, [int k = 5]) : super(v.toInt() + k);
}

class H {
  factory H(int a, [int b]) = K.k;
}

class K implements H {
  final int a, b;
  K.k(this.a, [this.b = 7]);
}

void main() {
  final f = N().m;
  print(f(1));
  print(f(2, 'x'));
  print(Sub().m(3));
  F Function(int) r = F.r;
  print(r(3).v);
  print(F.r(4).v);
  final h = H.new;
  print((h(1) as K).b);
  print((h(1, 2) as K).b);
  print((H(1) as K).b);
  try {
    F.r(1.5 as dynamic);
  } on TypeError {
    print('TE');
  }
  try {
    dynamic d = r;
    d(1.5);
  } on TypeError {
    print('TE');
  }
  try {
    F.ext();
  } on NoSuchMethodError {
    print('NSM');
  }
  try {
    F(1).e();
  } on NoSuchMethodError {
    print('NSM');
  }
  var c = r.call;
  print(c(6).v);
  print(r.runtimeType == c.runtimeType);
  var s = 'a'.toString;
  print(s());
  Object o = 5;
  var t = o.toString;
  print(t());
  o = F(1);
  print((o.hashCode) == o.hashCode);
}
