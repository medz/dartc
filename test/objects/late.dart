// A late variable belongs to each instance of a generic class and to each
// application of a mixin.

int log(int n) {
  print('init $n');
  return n;
}

class A<T> {
  late final T v;
  late int k = log(4);
  final int z;
  A(this.z);
  void put(T x) {
    v = x;
  }

  T get twice => v;
}

mixin M {
  late final String name = 'm${log(8)}';
  late double w;
}

class B extends A<int> with M {
  B() : super(3);
}

class C with M {
  int q = 1;
}

void main() {
  final a = A<String>(1);
  a.put('x');
  print(a.v);
  print(a.k);
  a.k = 9;
  print(a.k);
  try {
    a.put('y');
  } catch (_) {
    print('twice');
  }
  final b = B();
  print(b.name);
  print(b.name);
  try {
    print(b.w);
  } catch (_) {
    print('unset');
  }
  b.w = 1.5;
  print(b.w);
  b.put(5);
  print(b.v + 1);
  final c = C();
  print(c.name);
  M m = c;
  print(m.name);
  m = b;
  print(m.name);
  A<num> n = b;
  print(n.v);
  A<Object> o = a;
  print(o.v);
  // A closure that reads a late variable captures none of what only the
  // initializer declares.
  final numbers = [1, 2, 3];
  late final sums = [
    for (final x in numbers)
      if (x case final y when y > 1) () => x + y,
  ];
  final read = () => sums;
  print([for (final sum in read()) sum()]);
}
