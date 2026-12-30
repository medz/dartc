// The conversions are what this is about.
// ignore_for_file: implicit_call_tearoffs

class Taker<T>() {
  final List<Object?> log = [];
  void call(T a, [String b = '-']) => log.add((a, b));
}

class Maker<K, V>(final V value) {
  V call(K k) => value;
}

class Sub() extends Maker<int, String> {
  this : super('sub');
}

mixin Calling<T> {
  T? last;
  T call(T x) => last = x;
}

class Mixed() with Calling<int> {}

class Generic<T>() {
  Map<T, U> call<U>(T t, U u) => {t: u};
}

extension type Wrapped<T>(T it) {
  T call(int times) => it;
}

class Same<T>() {
  T call(T x) => x;
  Function get asFunction => this;
  T Function(T) get typed => this;
  Function? get maybe => this;
}

class Bounded<T, F extends Same<T>>(var F f) {
  T Function(T) get function => f;
  Function get any => f;
}

Function pass(Function f) => f;
T applied<T>(T Function(T) f, T x) => f(x);

class Applying<X, Y extends X Function(X)>(final Y f) {
  X m(X value) => f(value);
}

class Named(super.f)
    extends Applying<String, String Function(String, {int i})> {
  @override
  String m(String value) => f(value, i: 42);
}

class Holding<T extends Function>(final T f) {}

class Optional(super.f) extends Holding<int Function(int, [int])> {
  int go() => f(1, 2);
}

void main() {
  final taker = Taker<bool>();
  Function c = taker;
  c(true);
  c(false, 'b');
  void Function(bool) typed = taker;
  typed(true);
  print(taker.log);
  print([
    c is void Function(bool),
    c is void Function(String),
    c is void Function(Object?),
  ]);
  Function none = Maker<int, String>('m');
  print(none(1));
  print(pass(Sub())(2));
  print(pass(Mixed())(3));
  String Function(int) f = Sub();
  print(f(1));
  Map<int, String> Function(int, String) g = Generic<int>();
  print(g(1, 'a'));
  Function h = Generic<int>();
  print(h<String>(1, 'a'));
  Function w = Wrapped('w');
  print(w(1));
  print([
    Same<int>().asFunction(1),
    Same<int>().typed(2),
    Same<int>().maybe!(3),
  ]);
  final b = Bounded<int, Same<int>>(Same<int>());
  print([b.function(4), b.any(5), applied(Same<int>(), 6)]);
  List<Function> fs = [Same<String>(), Maker<int, int>(7)];
  print([fs[0]('x'), fs[1](0)]);
  Function? later;
  later ??= Same<double>();
  print(later(1.5));
  Same<num> up = Same<int>();
  num Function(num) k = up;
  try {
    print(k(1.5));
  } on TypeError {
    print('TypeError');
  }
  print(Named((String s, {int i = -1}) => '$s and $i').m('24'));
  final Applying<String, String Function(String)> a = Named(
    (s, {i = 3}) => '$s-$i',
  );
  print(a.m('x'));
  print(Optional((a, [b = 5]) => a + b).go());
  print(Holding<int Function(int, [int])>((a, [b = 5]) => a * 10 + b).f(1, 2));
  print(
    Holding<int Function(int, {int k})>((a, {k = 5}) => a * 10 + k).f(1, k: 3),
  );
}
