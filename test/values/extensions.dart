// Members of extensions and extension types are chosen by static types.
extension Doubling on int {
  int get twice => this * 2;
  int plus(int n, {int by = 1}) => this + n * by;
  int operator [](int i) => (this >> i) & 1;
  static int uses = 0;
  static int count() => ++uses;
}

extension on String {
  String shout() => '$this!';
  bool get blank => isEmpty;
}

extension on String? {
  String get orNone => this ?? 'none';
}

extension on int? {
  int? operator +(int n) => switch (this) {
    final value? => value + n,
    null => null,
  };
}

extension Pairs on (int, int) {
  int get sum => $1 + $2;
  (int, int) flip() => ($2, $1);
}

extension Boxed on Box {
  int get next => value + 1;
  set next(int n) => value = n - 1;
  Box operator +(Box other) => Box(value + other.value);
  Box operator -() => Box(-value);
  int call(int n) => value * n;
  void operator []=(int i, int v) {
    value = i * v;
  }

  int operator [](int i) => value + i;
}

extension Lists<T> on List<T> {
  T get last2 => this[length - 1];
  int counted() => length;
  T pick(int i) => this[i];
}

extension Any<T extends Object> on T {
  T same() => this;
}

class Box(var int value) {
  int call(int n) => value + n;
}

extension type const Id(int value) {
  static const none = Id(0);
  static int made = 0;
  Id.next(Id last) : this(last.value + 1);
  Id.half(int n) : value = n ~/ 2, assert(n >= 0) {
    made++;
  }
  factory Id.parsed(String text) => Id(text.length);
  Id operator +(Id other) => Id(value + other.value);
  bool operator <(Id other) => value < other.value;
  Id get next => Id.next(this);
  int scaled(int by) => value * by;
  bool get isNone => this == none;
  int get twice => 100;
}

extension type Meters(double _length) implements double {
  double get feet => _length * 4;
  Meters add(Meters m) => Meters(this + m);
}

extension type Wrap<T>(T it) {
  T get out => it;
  Wrap<T> again() => Wrap(it);
  Wrap<R> to<R>(R r) => Wrap<R>(r);
}

extension type Shape(Box box) implements Box {
  int get area => value * value;
}

extension type Maybe(int? n) {
  int get orZero => n ?? 0;
}

Id? find(int n) => n > 0 ? Id(n) : null;
void main(List<String> args) {
  final n = args.length + 3;
  print(
    '${n.twice} ${n.plus(2)} ${n.plus(2, by: 10)} ${n[0]}${n[1]}${n[2]} ${Doubling(n).twice} ${Doubling.count()} ${Doubling.uses}',
  );
  print('${'a$n'.shout()} ${''.blank}');
  String? s = n > 3 ? 'some' : null;
  print(s.orNone);
  print('${(n, 4).sum} ${(n, 4).flip().$1}');
  // `++i` has the type that the operator returns.
  int? i = n > 3 ? n : null;
  print('${++i} $i');
  final box = Box(n);
  box.next = 9;
  print('${box.next} ${box.value}');
  box.next += 2;
  print(box.value);
  box.next++;
  print(box.value);
  print('${(box + box).value} ${(-box).value} ${box(2)} ${Boxed(box)(2)}');
  box[3] = 4;
  print('${box.value} ${box[1]}');
  box[2] += 5;
  print(box.value);
  Box? none = n > 3 ? box : null;
  print(none?.next);
  print(Boxed(none ?? Box(1)).next);
  print(
    '${[1, 2, n].last2} ${['a', 'b'].counted()} ${[1.5, 2.5].pick(1)} ${n.same()} ${'x'.same()}',
  );
  var id = Id(n);
  id += Id(4);
  print(
    '${id.value} ${id.next.value} ${id < Id(3)} ${id.scaled(3)} ${id.isNone} ${Id.none.isNone} ${id.twice}',
  );
  print(
    '${Id.half(n * 2).value} ${Id.made} ${Id.parsed('four').value} ${Id.next(id).value}',
  );
  Object o = id as Object;
  print('${o is int} ${o is Id} ${o == id.value} ${(o as Id).next.value} $o');
  print('${find(n)?.value} ${find(0)?.value} ${find(0) == null}');
  final m = Meters(n + 0.5);
  print('${m.feet} ${m.add(m)} ${m + 1} ${m.floor()}');
  final w = Wrap('t$n');
  print('${w.out} ${w.again().out} ${w.to(n).out} ${w.to(2.5).out}');
  final shape = Shape(Box(5));
  print('${shape.area} ${shape.value} ${shape.next}');
  shape.value = 7;
  print(shape.area);
  print('${Maybe(null).orZero} ${Maybe(n).orZero}');
  final ids = [Id(1), Id(n)];
  print('${ids[1].value} ${ids.last2.next.value}');
  final few = n > 3 ? [n] : null;
  print(few?.last2);
  switch (id) {
    case Id(value: final v) when v > 7:
      print('big $v');
    case Id(:final value):
      print('small $value');
  }
}
