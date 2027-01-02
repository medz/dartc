// What a class has above it fits a bound, and the type of a constant, with the
// representation of an extension type in the place of that.
extension type const Wrap(double value) {}

extension type const Maybe(double? value) {}

abstract interface class Maker<T>() {
  T make();
}

class const WrapMaker() implements Maker<Wrap> {
  @override
  Wrap make() => const Wrap(18.5);
}

@pragma('vm:never-inline')
Object? hide(Object? o) => o;

class Held<T extends Maker<Wrap>>(final T maker) {
  double get value => maker.make().value;
  bool has(Object? o) => o is T;
  Object again() => Held<T>(maker);
}

bool listed<T extends List<Wrap>>(T list) => list is List<double>;
bool one<T extends Wrap>(T v) => v is double;
bool notInt<T extends Wrap>(T v) => v is int;
bool isNull<T extends Maybe>(T v) => v == null;
T make<M extends Maker<T>, T extends Wrap>(M m) => m.make();
void bounded<T extends Maker<Wrap>>(T t) => print(t is Maker<double>);
typedef F = T Function<T extends Maker<Wrap>>(T);
typedef G = T Function<T extends Maker<double>>(T);
T id<T extends Maker<Wrap>>(T t) => t;

class Caller() {
  double go<T extends Maker<Wrap>>(T t) => t.make().value;
}

const Object some = WrapMaker();
const seen = some is Maker<Wrap>;
const seenErased = some is Maker<double>;

class const Keep<T>(final T v) {}

const same = identical(Keep<Wrap?>(null), Keep<double?>(null));

void main() {
  final h = Held(WrapMaker());
  print([
    h.value,
    h.has(WrapMaker()),
    h.has(1),
    hide(h) is Held<Maker<Wrap>>,
    hide(h) is Held<WrapMaker>,
    h.again() is Held,
  ]);
  print(hide(Held<Maker<Wrap>>(WrapMaker())) is Held<Maker<Wrap>>);
  print([
    listed(<Wrap>[Wrap(1)]),
    one(Wrap(1)),
    notInt(Wrap(1)),
    isNull(Maybe(null)),
    isNull(Maybe(1)),
  ]);
  print(make<WrapMaker, Wrap>(WrapMaker()).value);
  bounded(WrapMaker());
  print([hide(id) is F, hide(id) is G]);
  dynamic d = Caller();
  print(d.go(WrapMaker()));
  print(d.go<WrapMaker>(WrapMaker()));
  try {
    d.go<Maker<int>>(WrapMaker());
    print('bad');
  } on TypeError {
    print('TypeError');
  }
  print([seen, seenErased, same]);
  Function f = id;
  print(f(WrapMaker()).make());
}
