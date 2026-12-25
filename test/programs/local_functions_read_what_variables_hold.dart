// A local function reads what a variable holds, whatever that started with.
class A<T> {
  final T v;
  const A(this.v);
  factory A.of(T v) = B<T>;
  factory A.two(T v) => A.of(v);
  String who() => 'A$v';
}

class B<T> extends A<T> {
  const B(super.v);
  String who() => 'B<$T>$v';
}

class C implements A<int> {
  int get v => 9;
  String who() => 'C';
}

List<int> other(int n) => n > 0 ? List.filled(2, n) : const [1, 2, 3];
void run(int n) {
  var a = <int>[1];
  if (n > 0) a = other(n);
  int fa() => a.length + a.first;
  print(fa());
  final c = const <int>[4, 5];
  int fc() => c.length + c.last;
  print(fc());
  try {
    (() => c.add(1))();
  } on UnsupportedError {
    print('unsupported');
  }
  const d = <int>[7];
  int fd() => d.length + d.first;
  print(fd());
  try {
    (() => d.add(1))();
  } on UnsupportedError {
    print('unsupported');
  }
  const e = {1: 2};
  print((() => e[1])());
  const g = {1, 2};
  print((() => g.contains(n))());
  final x = A.of(n), y = A<num>.two(n), z = const A<int>(3);
  print((() => x.who() + y.who() + z.who())());
  A<int> w = B(n);
  if (n == 1) w = C();
  print((() => w.who())());
  A<int> q = B(n);
  final t = () => q.who();
  if (n == 1) q = C();
  print(t());
  late final A<int> l = B(n);
  print((() => l.who())());
  late A<int> m = B(n);
  if (n == 0) m = C();
  print((() => m.who())());
  final Object? nul = null;
  final v = nul == null ? null : <int>[];
  print((() => v?..add(1))());
  for (final Iterable<int> s = <int>[n]; ;) {
    print((() => s.length)());
    break;
  }
  for (var s = <int>[n], i = 0; i < 2; i++) {
    print((() => s.length)());
    s = other(i);
  }
  final (List<int> p, _) = (other(n), 1);
  print((() => p.length)());
}

void main() {
  for (var i = 0; i < 3; i++) run(i);
}
