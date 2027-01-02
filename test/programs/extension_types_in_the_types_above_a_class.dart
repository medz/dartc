// An extension type is its representation at run time, in the types that a
// class has above it too.
import 'dart:collection';

extension type const Wrap(double value) {}

extension type const Maybe(double? value) {}

extension type const Count(int value) {}

extension type const Flag(bool value) {}

extension type const Name(String value) {}

extension type const Pair((int, double) value) {}

extension type const Box<T>(T value) {}

extension type Call(int Function(int) value) {}

extension type const Sub(int value) implements int {}

abstract interface class Maker<T>() {
  T make();
}

class WrapMaker() implements Maker<Wrap> {
  @override
  Wrap make() => Wrap(18.5);
}

class MaybeMaker() implements Maker<Maybe> {
  @override
  Maybe make() => Maybe(1.5);
}

class CountMaker() implements Maker<Count> {
  @override
  Count make() => Count(18);
}

class FlagMaker() implements Maker<Flag> {
  @override
  Flag make() => Flag(true);
}

class NameMaker() implements Maker<Name> {
  @override
  Name make() => Name('name');
}

class PairMaker() implements Maker<Pair> {
  @override
  Pair make() => Pair((3, 4.5));
}

class BoxMaker<T>(final T value) implements Maker<Box<T>> {
  @override
  Box<T> make() => Box(value);
}

class OptMaker() implements Maker<Wrap?> {
  @override
  Wrap? make() => Wrap(2.5);
}

class SubMaker() implements Maker<Sub> {
  @override
  Sub make() => Sub(7);
}

class CallMaker() implements Maker<Call> {
  @override
  Call make() => Call((x) => x + 1);
}

class RecMaker() implements Maker<(Wrap, Count)> {
  @override
  (Wrap, Count) make() => (Wrap(1.5), Count(2));
}

T run<T>(Maker<T> maker) => maker.make();

abstract class Base<T>() {
  T? last;
  List<T> all = [];
  T keep(T value) {
    all.add(value);
    return last = value;
  }

  Type get type => T;
  bool holds(Object? o) => o is T;
}

class WrapBase() extends Base<Wrap> {}

class WrapsBase() extends Base<List<Wrap>> {}

class Deep() extends WrapBase {
  @override
  Wrap keep(Wrap value) => super.keep(Wrap(value.value * 2));
}

mixin Keeps<T> {
  T? kept;
  T keepIt(T value) => kept = value;
  Type get kind => T;
}

class WithWrap() with Keeps<Wrap> {}

class WithList = Object with Keeps<List<Count>>;

mixin OnBase on Base<Wrap> {
  Wrap twice(Wrap w) => keep(Wrap(w.value * 2));
}

class OnWrap() extends Base<Wrap> with OnBase {}

class Wraps() extends Iterable<Wrap> {
  @override
  Iterator<Wrap> get iterator => [Wrap(1.5), Wrap(2.5)].iterator;
}

class WrapList() extends ListBase<Count> {
  final inner = <Count>[];
  @override
  int get length => inner.length;
  @override
  set length(int n) => inner.length = n;
  @override
  Count operator [](int i) => inner[i];
  @override
  void operator []=(int i, Count v) => inner[i] = v;
  @override
  void add(Count v) => inner.add(v);
}

enum E() implements Maker<Wrap> {
  a,
  b;

  @override
  Wrap make() => Wrap(index + 0.5);
}

enum F<T>(final T t) with Keeps0<T> {
  a<Wrap>(Wrap(3.5)),
}

mixin Keeps0<T> {
  Type get kind0 => T;
}

class Ordered() implements Comparable<Sub> {
  @override
  int compareTo(Sub other) => other + 1;
}

@pragma('vm:never-inline')
Object hide(Object o) => o;

T call<T>(Base<T> b, T v) => b.keep(v);
T mix<T>(Keeps<T> b, T v) => b.keepIt(v);

void main() {
  print(run(WrapMaker()).value);
  print(run(MaybeMaker()).value);
  print(run(CountMaker()).value);
  print(run(FlagMaker()).value);
  print(run(NameMaker()).value);
  print(run(PairMaker()).value);
  print(run(BoxMaker(4.5)).value);
  print(run(BoxMaker('s')).value);
  print(run(OptMaker())?.value);
  print(run(SubMaker()) + 1);
  print(run(CallMaker()).value(4));
  print(run(RecMaker()));
  final Object w = hide(WrapMaker());
  print([
    w is Maker<Wrap>,
    w is Maker<double>,
    w is Maker<num>,
    w is Maker<int>,
  ]);
  print((w as Maker<double>).make() + 1);
  final Maker<Wrap> made = WrapMaker();
  print(made.make().value);
  print([
    for (final Maker<Object?> m in [WrapMaker(), CountMaker(), NameMaker()])
      m.make(),
  ]);
  final Object b = hide(BoxMaker<int>(3));
  print([b is Maker<Box<int>>, b is Maker<int>, b is Maker<String>]);

  final base = WrapBase();
  print([
    base.keep(Wrap(1.5)).value,
    base.last?.value,
    base.type,
    base.all,
    base.all.runtimeType,
  ]);
  print([base.holds(1.5), base.holds(1), call(base, Wrap(2.5)).value]);
  print([
    hide(base) is Base<Wrap>,
    hide(base) is Base<double>,
    hide(base) is Base<int>,
  ]);
  final lists = WrapsBase();
  print([
    call(lists, [Wrap(5.5)]).first.value,
    lists.type,
    hide(lists) is Base<List<double>>,
    hide(lists) is Base<List<Wrap>>,
  ]);
  final deep = Deep();
  print([call(deep, Wrap(1.5)).value, deep.last, hide(deep) is Base<Wrap>]);
  final m = WithWrap();
  print([
    mix(m, Wrap(1.5)).value,
    m.kept,
    m.kind,
    hide(m) is Keeps<Wrap>,
    hide(m) is Keeps<double>,
  ]);
  final ml = WithList();
  print([
    mix(ml, [Count(1)]).first.value,
    ml.kind,
    hide(ml) is Keeps<List<Count>>,
    hide(ml) is Keeps<List<int>>,
  ]);
  final on = OnWrap();
  print([on.twice(Wrap(1.5)).value, on.last, hide(on) is OnBase]);
  final ws = Wraps();
  print([
    hide(ws) is Iterable<Wrap>,
    hide(ws) is Iterable<double>,
    ws.toList().runtimeType,
  ]);
  print([
    ws.first.value,
    ws.map((w) => w.value * 2).toList(),
    ws,
    [...ws],
    <double>[for (final w in ws) w.value],
  ]);
  final wl = WrapList()
    ..add(Count(3))
    ..add(Count(1));
  wl.sort((a, b) => a.value - b.value);
  print([
    wl,
    hide(wl) is List<int>,
    hide(wl) is List<Count>,
    hide(wl) is List<double>,
    wl.reversed.first.value,
  ]);
  print([run(E.b).value, hide(E.a) is Maker<double>]);
  print([F.a.kind0, F.a.t.value]);
  print([
    hide(Ordered()) is Comparable<int>,
    hide(Ordered()) is Comparable<Sub>,
    hide(Ordered()) is Comparable<String>,
  ]);
  try {
    (hide(base) as Base<Object?>).keep('x');
    print('bad');
  } on TypeError {
    print('TypeError');
  }
  try {
    print((hide(w) as Maker<int>).make());
  } on TypeError {
    print('TypeError');
  }
  switch (hide(WrapMaker())) {
    case Maker<Count>():
      print('count');
    case Maker<Wrap>(:final make):
      print(make().value);
  }
  dynamic d = hide(deep);
  print(d.keep(Wrap(1.0)));
  Wrap Function(Wrap) tear = base.keep;
  print([tear(Wrap(9.5)).value, tear is double Function(double)]);
}
