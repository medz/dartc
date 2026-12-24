// Types that share code are told apart where a program asks.

class Animal {}

class Cat extends Animal {}

class Box<T> {
  T value;
  Box(this.value);
  bool accepts(Object? other) => other is T;
  void put(T next) => value = next;
  void putFirst((T, int) pair) => value = pair.$1;
  T Function() get giver =>
      () => value;
  void putGiver(T Function() next) => value = next();
  Type get type => T;
  Box<List<T>> get wrapped => Box([value]);
  Box<T> Function(T) get maker => Box<T>.new;
  bool Function(Object?) get test =>
      (other) => other is Map<String, T>;
}

class Pair<A, B> extends Box<(A, {B second})> {
  Pair(A first, B second) : super((first, second: second));
  Pair<B, A> get turned => Pair(value.second, value.$1);
}

class Maker<T> {
  T Function() make;
  Maker(this.make);
  T Function() get() => make;
  void set(T Function() next) => make = next;
  bool isLike(Maker<T> other) => make == other.make;
}

void give(Maker<Animal> to, Maker<Animal> from) => to.set(from.get());

bool areLike(Maker<Animal> a, Maker<Animal> b) => a.isLike(b);

// Each call has a larger type argument than the last one.
String nested<T>(int depth) => depth == 0 ? '$T' : nested<List<T>>(depth - 1);

int depthOf<T>(Box<T> box, int depth) => depth == 0
    ? '${box.type}'.split('<').length
    : depthOf(box.wrapped, depth - 1);

T checked<T extends Animal>(Object? value) => value as T;

bool refuses(void Function() act) {
  try {
    act();
  } on TypeError {
    return true;
  }
  return false;
}

class Limited<T extends num> {
  X same<X extends T>(X x) => x;

  bool get isLimit => same is X Function<X extends int>(X);
}

/// What a call may leave out belongs to the type of a function.
List<bool> shapes<T>(Object f) => [f is T Function(), f is T Function([T?])];
Cat optional([Cat? given]) => given ?? Cat();

/// Lists that are known by their types alone, each of which admits lists that
/// hold their elements in other ways. What takes a list as a block does too.
class Lists(
  final List<String> texts,
  final List<(int, Object?)> pairs,
  final List<(int, Object?)?> gaps,
  final List<Object?> any,
) {
  List<Object?> choose(int i) => i == 0
      ? texts
      : i == 1
      ? any
      : i == 2
      ? pairs
      : gaps;

  /// Only one of two is asked for here, and the wider one comes last or first.
  Object? first(bool narrow) => (narrow ? texts : any)[0];
  Object? last(bool narrow) => (narrow ? pairs : any).last;
  Object? wide(bool wide) => (wide ? gaps : pairs).last;

  int sum() {
    var sum = 0;
    for (final (n, _) in pairs) {
      sum += n;
    }
    return sum;
  }
}

void main() {
  final cats = Box(Cat()), animals = Box(Animal()), texts = Box('a');
  // An instance has the type arguments that made it, whatever code it shares.
  print([
    for (final b in [cats, animals, texts]) b.accepts(Cat()),
  ]);
  print([
    for (final b in [cats, animals, texts]) b.type,
  ]);
  print([
    for (final b in <Object>[cats, animals, texts]) b is Box<Animal>,
  ]);

  // A parameter that a type argument makes covariant is checked at the call.
  Box<Animal> alias = cats;
  print(refuses(() => alias.put(Animal())));
  alias.put(Cat());
  animals.put(Cat());

  // Each instance of a generic function is a function object of its own type.
  final maker = cats.maker;
  print([maker is Box<Cat> Function(Cat), maker is Box<Never> Function(Cat)]);
  print([cats.test(<String, Cat>{}), cats.test(<String, Animal>{})]);
  final asCat = checked<Cat>, asAnimal = checked<Animal>;
  print([asCat == checked<Cat>, asCat as Object == asAnimal]);
  print([refuses(() => asCat(Animal())), refuses(() => asAnimal(Animal()))]);

  final Object turned = Pair('a', 1).turned;
  print([turned is Pair<int, String>, turned is Pair<String, int>]);
  print([turned is Box<(num, {Object second})>, turned is Box<(int, String)>]);

  // Only the bound of a function names the type argument of its class.
  final Limited<num> limited = Limited<int>();
  print([refuses(() => limited.same as num Function(num)), limited.isLimit]);

  print([
    shapes<Animal>(optional),
    shapes<Cat>(optional),
    shapes<Cat>(Cat.new),
  ]);

  print(nested<int>(3));
  print(depthOf(texts, 20));
  // What one instance gives has not the type argument of another one.
  final mixed = [cats, Box<Animal>(Cat()), Box<Animal>(Animal())];
  print([
    for (final to in mixed)
      [
        for (final from in mixed) refuses(() => to.put(from.value)),
        for (final from in mixed)
          refuses(() => to.wrapped.value[0] = from.wrapped.value[0]),
      ],
  ]);
  // Neither has a record of it, a function that gives it or the instance.
  print([
    for (final from in mixed)
      refuses(() => mixed.first.putFirst((from.value, 0))),
  ]);
  Maker<Cat> cat() => Maker(Cat.new);
  Maker<Animal> animal() => Maker(Animal.new);
  print([
    refuses(() => give(cat(), cat())),
    refuses(() => give(cat(), animal())),
    refuses(() => areLike(cat(), cat())),
    refuses(() => areLike(cat(), animal())),
  ]);
  for (final lists in [
    Lists(['a'], [(1, 'b'), (2, null)], [null, (3, 'c')], <int>[4, 5]),
    Lists(['d'], <(int, int)>[(6, 7), (8, 9)], <Null>[null], <double>[1.5]),
    Lists(['e'], <(int, Null)>[(2, null)], <(int, int)?>[(3, 4)], [true]),
    Lists(
      ['f'],
      <(int, String)>[(5, 'g')],
      <(int, int)>[(1, 1)],
      <(int, int)>[(0, 1)],
    ),
  ]) {
    print([
      for (var i = 0; i < 4; i++) lists.choose(i),
      for (final b in [true, false]) ...[
        lists.first(b),
        lists.last(b),
        lists.wide(b),
      ],
      lists.sum(),
      [...lists.pairs]..addAll(lists.pairs),
    ]);
  }
}
