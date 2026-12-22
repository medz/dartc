// A generic class or function keeps its type arguments, and a value read
// through a wider type has the representation of that type.

class Box<T> {
  T value;
  Box(this.value);
  T get twice => value;
  void set(T v) {
    value = v;
  }

  @override
  String toString() => 'Box($value)';
  Box<T> copy() => Box<T>(value);
}

class Animal {
  final int n;
  Animal(this.n);
  int legs() => 4;
  @override
  String toString() => 'Animal$n';
}

class Cat extends Animal {
  Cat(super.n);
  @override
  int legs() => 3;
  @override
  String toString() => 'Cat$n';
}

class Dog extends Animal {
  Dog(super.n);
}

class Pair<A, B> extends Box<A> {
  final B second;
  Pair(super.value, this.second);
  B other() => second;
}

class IntBox extends Box<int> {
  IntBox(super.value);
  @override
  int get twice => value * 2;
}

abstract class Shape<T> {
  T area();
  T doubled(T Function(T)? f) => area();
}

class Sq extends Shape<double> {
  final double s;
  Sq(this.s);
  @override
  double area() => s * s;
}

class Rect extends Shape<int> {
  final int w, h;
  Rect(this.w, this.h);
  @override
  int area() => w * h;
}

num read(Box<num> b) => b.value;
int legs(Box<Animal> b) => b.value.legs();
T id<T>(T x) => x;
T pick<T>(bool c, T a, T b) => c ? a : b;
Box<T> wrap<T>(T x) => Box<T>(x);

class LL<T> {
  final T head;
  final LL<T>? tail;
  LL(this.head, this.tail);
  int get length => 1 + (tail?.length ?? 0);
  LL<T> push(T x) => LL<T>(x, this);
}

void main(List<String> args) {
  final a = Box<int>(3 + args.length),
      b = Box<double>(2.5),
      c = Box<Cat>(Cat(1)),
      d = Box<String>('hi'),
      e = Box<int?>(null),
      f = Box<num>(4.5);
  print(a);
  print(b);
  print(c);
  print(d);
  print(e);
  print(f);
  a.set(a.twice + 1);
  print(a.value);
  b.value = 7.25;
  print(b.value + 1);
  print(read(a));
  print(read(b));
  print(read(f));
  print(read(IntBox(21)));
  print(legs(c));
  print(legs(Box<Dog>(Dog(2))));
  print(legs(Box<Animal>(Animal(3))));
  final p = Pair<int, String>(9, 'nine');
  print(p.other());
  print(p.value);
  print(p);
  print(id<int>(4));
  print(id('s'));
  print(id<Animal>(Cat(8)).legs());
  print(pick(args.length == 0, 1.5, 2.5));
  print(pick<num>(args.length == 0, 1, 2.5));
  print(wrap(5).value);
  print(wrap(wrap('deep')).value.value);
  LL<int>? l = LL<int>(1, null);
  l = l.push(2).push(3);
  print(l.length);
  print(l.head);
  LL<Animal> m = LL<Cat>(Cat(4), null);
  print(m.length);
  print(m.head);
  Object o = a;
  print(o is Box<int>);
  print(o is Box<num>);
  print(o is Box<String>);
  print(o is Box);
  print(o is IntBox);
  final Box<num> bn = args.length == 0 ? a : f;
  print(bn is Box<int>);
  print(bn.twice);
  print(bn.copy());
  print(a.copy());
  print(IntBox(5).twice);
  print(Sq(1.5).area());
  Shape<num> s = args.length == 0 ? Rect(3, 4) : Sq(2.0);
  print(s.area());
}
