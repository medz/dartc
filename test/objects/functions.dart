// Functions are objects: what they capture, which targets a call reaches and
// when two are equal.
int twice(int x) => x * 2;
int thrice(int x) => x * 3;
T same<T>(T x) => x;
String show(Object? x) => 'show $x';

class Counter {
  int n;
  Counter(this.n);
  int add(int by) => n += by;
  int Function() later() =>
      () => ++n;
  int Function(int) get adder => add;
  void Function() reset() {
    return () {
      n = 0;
    };
  }
}

class Loud extends Counter {
  Loud(super.n);
  @override
  int add(int by) => super.add(by * 10);
  int Function(int) get parent => super.add;
}

class Point {
  final int x, y;
  const Point(this.x, this.y);
  Point.square(int side) : this(side, side);
  factory Point.of(int x) => Point(x, x + 1);
}

int apply(int Function(int) f, int x) => f(x);
int Function(int)? pick(int n) => n == 0
    ? twice
    : n == 1
    ? (x) => x + n
    : null;
int Function() counter() {
  var n = 0;
  return () => ++n;
}

int fib(int n) {
  int go(int n) => n < 2 ? n : go(n - 1) + go(n - 2);
  return go(n);
}

void Function() twiceOf(void Function() f) => () {
  f();
  f();
};
final int Function(int) top = (x) => x - 1;
int Function(int) changing = twice;
const constant = thrice;
void main(List<String> args) {
  final n = args.length;
  print(
    '${apply(twice, 4)} ${apply((x) => x + n, 4)} ${pick(n)!(5)} ${pick(1)!(5)} ${pick(2)?.call(1)}',
  );
  final a = counter(), b = counter();
  a();
  a();
  print('${a()} ${b()}');
  print(fib(15));
  var total = 0;
  final each = [twice, thrice, (int x) => x + total];
  for (var i = 0; i < 3; i++) {
    total += each[i](3);
  }
  print(total);
  final fs = <int Function()>[];
  for (var i = 0; i < 3; i++) {
    fs.add(() => i++);
  }
  print('${fs[0]()} ${fs[1]()} ${fs[2]()} ${fs[0]()}');
  final gs = <int Function()>[];
  var j = 0;
  while (j < 3) {
    final k = j * j;
    gs.add(() => k + j);
    j++;
  }
  print('${gs[0]()} ${gs[2]()}');
  final c = Counter(5), d = Loud(5);
  final later = c.later();
  later();
  later();
  print('${c.n} ${c.adder(3)} ${d.adder(3)} ${d.parent(1)}');
  c.reset()();
  print(c.n);
  final Counter e = n == 0 ? d : c;
  final add = e.add;
  print(
    '${add(1)} ${e.add == e.add} ${c.add == d.add} ${add == d.add} ${d.parent == d.adder}',
  );
  print(
    '${twice == twice} ${identical(twice, twice)} ${twice == thrice} ${same<int> == same<int>} ${later == c.later()}',
  );
  final make = [
    Point.new,
    Point.square == Point.new ? Point.new : (int a, int b) => Point(b, a),
  ];
  print('${make[0](1, 2).x} ${make[1](1, 2).x}');
  final sq = Point.square, of = Point.of;
  print('${sq(4).y} ${of(4).y}');
  int Function(int) s = same;
  String Function(String) t = same<String>;
  print('${s(3)} ${t('t')}');
  var steps = 0;
  final four = twiceOf(twiceOf(() => steps++));
  four();
  print(steps);
  print('${top(1)} ${changing(2)} ${constant(2)}');
  changing = constant;
  print(changing(2));
  Object o = twice;
  print(
    '${o is int Function(int)} ${o is String Function(int)} ${o is Function} ${o is int}',
  );
  if (o is int Function(int)) print(o(8));
  Function g = show;
  print(g(3));
  print(Function.apply(g, [4]));
  String opt(int a, [int b = 2]) => '$a $b';
  String named(int a, {int b = 3, String c = 'c'}) => '$a $b $c';
  final String Function(int, {String c}) nn = named;
  print('${opt(1)} ${opt(1, 5)} ${nn(1, c: 'x')}');
  late final lazy = () {
    total++;
    return total;
  }();
  final reads = () => lazy;
  final before = total;
  print('${reads() - before} ${reads() - before} ${total - before}');
  void Function(int)? maybe = n > 0 ? (x) {} : null;
  print(maybe == null);
  maybe = (x) => total = x;
  maybe(1);
  print(total);
}
