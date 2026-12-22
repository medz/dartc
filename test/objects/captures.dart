// What closures and torn-off methods hold, and what a call finds there.
class Animal {}

class Cat extends Animal {}

class Dog extends Animal {}

class Keeper<T> {
  Keeper(this.feed);
  final void Function(T) feed;
  void give(T x) => print('gave');
  void Function(T) get again => feed;
}

class Cell<T> {
  T value;
  Cell(this.value);
  void set(T v) {
    value = v;
  }
}

String attempt(void Function() f) {
  try {
    f();
    return 'fine';
  } on TypeError {
    return 'refused';
  }
}

class Box<T> {
  final T Function() make;
  final List<T> Function(T) wrap = (x) => [x];
  T Function()? cached;
  Box(this.make);
  T get() => (cached ??= () => make())();
  R map<R>(R Function(T) f) => f(make());
}

class Lazy {
  static int made = 0;
  static final int Function() next = () => ++made;
  late final int Function() self = () => seed + 1;
  final int seed;
  Lazy(this.seed) : twice = (() => seed * 2) {
    bump = () => seed + other;
  }
  final int Function() twice;
  late int Function() bump;
  int other = 1;
  void nest() {
    int go(int n) {
      int inner() => n + this.other + seed;
      return n == 0 ? inner() : go(n - 1);
    }

    print(go(3));
  }
}

extension on int {
  int plus(int o) => this + o;
  int Function() get next =>
      () => this + 1;
}

extension Gen<T> on List<T> {
  T pick(int i) => this[i];
}

mixin Named {
  String get name;
  String Function() get hello =>
      () => 'hello $name';
}

class Person with Named {
  @override
  final String name;
  Person(this.name);
  String call(String s) => '$name $s';
}

T Function(T) compose<T>(T Function(T) f, T Function(T) g) =>
    (x) => g(f(x));
int params(int a, [int Function(int) f = _id, int b = 1]) => f(a) + b;
int _id(int x) => x;
List<int> order = [];
int note(int x) {
  order.add(x);
  return x;
}

void main(List<String> args) {
  final n = args.length;
  final Keeper<Animal> plain = Keeper<Animal>((a) => print('any'));
  plain.feed(Dog());
  void Function(Animal) ok = plain.feed;
  ok(Cat());
  final Cell<num> cell = n == 0 ? Cell<int>(1) : Cell<num>(1);
  final set = cell.set;
  print(attempt(() => cell.set(2)));
  final box = Box<int>(() => n + 41);
  print(
    '${box.get()} ${box.get()} ${box.wrap(3)[0]} ${box.map((x) => 'm$x')} ${box.map<double>((x) => x / 2)}',
  );
  final lazy = Lazy(4);
  print(
    '${Lazy.next()} ${Lazy.next()} ${lazy.self()} ${lazy.twice()} ${lazy.bump()}',
  );
  lazy.other = 10;
  print(lazy.bump());
  lazy.nest();
  final p = 3.plus;
  print('${p(4)} ${8.next()} ${p == 3.plus} ${p == p}');
  final pick = [7, 8].pick;
  print(pick(1));
  final who = Person('Ann');
  print('${who.hello()} ${who('hi')}');
  final String Function(String) f = who;
  print(f('yo'));
  print(compose<int>((x) => x + 1, (x) => x * 2)(3));
  print(compose((String s) => '$s!', (s) => '$s?')('a'));
  print('${params(1)} ${params(1, (x) => x + n, 5)}');
  int Function() g;
  try {
    var k = 0;
    g = () => ++k;
    k = 10;
    throw 'x';
  } catch (e) {
    final s = '$e';
    g = () => s.length;
  }
  print(g());
  var sum = 0;
  void add(int x) {
    if (x > 0) {
      sum += x;
      add(x - 1);
    }
  }

  add(4);
  print(sum);
  for (var i = 0, j = 5; i < j; i += 2) {
    final k = () => i + j;
    j--;
    print(k());
  }
  final (int, int Function()) r = (1, () => n + 9);
  print(r.$2());
  final (a, b) = r;
  print(a + b());
  switch (r) {
    case (final x, final y) when y() > 5:
      print((() => x + y())());
  }
  var word = 'w';
  final say = () => word;
  word += 'x';
  print(say());
  double d = 0.5;
  int? maybe;
  final both = () {
    d *= 2;
    maybe = (maybe ?? 0) + 1;
    return '$d $maybe';
  };
  both();
  print('${both()} $d $maybe');

  // Each variable of a collection belongs to the function that builds it.
  final limits = [2, 3];
  List<int Function()> readers() => [
    for (final limit in limits)
      for (var i = 0; i < limit; i++)
        if ((i, limit) case (final x, final y) when x.isEven) () => x * y + i,
  ];
  print([for (final read in readers()) read()]);
  loopsOver();
}

/// A loop can assign each element to a variable that was there before.
void loopsOver() {
  int? n;
  final loop = () {
    for (n in [5, 6]) {}
  };
  loop();
  var last = 0;
  for (last in [1, 2, 3]) {
    if (last == 2) break;
  }
  print('$n $last');
}
