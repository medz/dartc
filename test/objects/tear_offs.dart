// A constructor of a generic class is a generic function, also through an
// alias, and Function.apply counts and names its arguments at run time.
// [Constructor tear-offs](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.15/constructor-tearoffs/feature-specification.md#L98-L229)

class C<T> {
  T? x;
  C([this.x]);
  C.n(T this.x);
  factory C.r(T x) = D<T>;

  /// The context names what the class declares, not what `C.n` is generic in.
  C<T> again(T x) {
    C<T> Function(T) make = C.n;
    return make(x);
  }
}

class D<T> extends C<T> {
  D(T super.x) : super.n();
}

class N<T extends num> {
  final T v;
  N(this.v);
}

typedef NList<T extends num> = List<T>;
typedef ListList<T> = List<List<T>>;
typedef MC<T> = C<T>;
int f(int a, [int b = 5, String? s]) => a + b + (s?.length ?? 0);
String g(int a, {required int k, String z = 'zz'}) => '$a $k $z';
T id<T>(T x) => x;
List<T> twice<T>(T x, bool again) {
  List<T> Function(T, bool) self = twice;
  return again ? [...self(x, false), x] : [x];
}

void main() {
  final c = C.new;
  print(c<int>(3).x);
  print(c<int>(3) is C<int>);
  print(c(3) is C<String>);
  print(C.new == C.new);
  print(identical(C.new, MC.new));
  print(identical(C.n, C.r));
  print(identical(C<int>.new, MC<int>.new));
  C<int> Function(int) h = C.n;
  print(h(4) is C<int>);
  final r = C.r;
  print(r<String>('s') is D<String>);
  dynamic dn = N.new;
  try {
    dn<String>('s');
  } on TypeError {
    print('TE');
  } catch (e) {
    print(e.runtimeType);
  }
  print(dn(5) is N<num>);
  try {
    dn('x');
  } on TypeError {
    print('TE');
  }
  final nl = NList.filled;
  print(nl<int>(2, 7) is List<int>);
  print(identical(NList.filled, List.filled));
  print(identical(NList.filled, NList.filled));
  final ll = ListList.filled;
  print(ll<int>(1, [3]) is List<List<int>>);
  print(ll(1, [3])[0][0]);
  print(identical(ListList<int>.filled, List<List<int>>.filled));
  print(List.filled is List<T> Function<T>(int, T));
  print(NList.filled is List<T> Function<T>(int, T));
  const k = C.n, k2 = C<int>.n;
  print(k == C.n);
  print(k2 == C<int>.n);
  print(k(3).x);
  const i = id<int>;
  print(i(4));
  print(i == id<int>);
  ;
  print(const [C.n, id<int>].length);
  List<dynamic>? args = [1];
  Map<Symbol, dynamic>? named;
  print(Function.apply(f, args));
  args.add(2);
  print(Function.apply(f, args, named));
  args.add('abc');
  print(Function.apply(f, args, {}));
  try {
    args.add(1);
    Function.apply(f, args);
  } on NoSuchMethodError {
    print('NSM');
  }
  named = {#k: 7};
  print(Function.apply(g, [1], named));
  named[#z] = 'q';
  print(Function.apply(g, args.sublist(0, 1), named));
  named[#w] = 1;
  try {
    Function.apply(g, [1], named);
  } on NoSuchMethodError {
    print('NSM');
  }
  try {
    Function.apply(g, args.sublist(0, 1), {});
  } on NoSuchMethodError {
    print('NSM');
  }
  try {
    Function.apply(f, args.sublist(2, 3));
  } on TypeError {
    print('TE');
  }
  print(Function.apply(id, args.sublist(2, 3)));
  print(Function.apply(C.n, args.sublist(0, 1)) is C<dynamic>);

  // The language's own functions are objects too.
  const same = identical;
  print([same(2, 2), same(2, 2.5), same('a', null)]);
  [1, null].forEach(print);
  const apply = Function.apply;
  print(apply(same, [1, 1]));

  // A constant keeps the type parameters of the alias that it came through.
  const lists = ListList.filled, numbers = NList<int>.empty;
  print(lists<int>(1, [3]));
  print([
    identical(lists, ListList.filled),
    identical(numbers, List<int>.empty),
  ]);
  print(C<Object>(1).again('s') is C<String>);
  print(twice(1, true) is List<int>);
}
