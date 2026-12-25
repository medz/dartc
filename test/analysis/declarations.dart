// Declarations whose types are not plain to see.
import 'dart:async' as async;
import 'dart:collection';

typedef Compare<T> = int Function(T a, T b);
typedef Pairs<K, V extends num> = Map<K, List<(K, {V value})>>;
typedef int Old(String text, [List<int> values]);

// Type arguments that are left out.
abstract class Ordered<T extends Comparable<T>> {
  T? get least;
  set least(T? value);
}

abstract class Linked<A extends Linked<A, B>, B extends List<A>> {}

abstract class Applied<T extends num, F extends int Function(T)> {}

late Ordered rawOrdered;
late Linked rawLinked;
late Applied rawApplied;
late Compare rawCompare;
late Pairs rawPairs;
late Old old;
late async.FutureOr<int?>? later;
late (int, {String b, List<int> a}) record;
late T Function<T extends List<S>, S>(T, S Function<U>(U, T), {required int z})
nested;

// Mixins whose type arguments follow from the class.
mixin Seen<E> on Iterable<E> {
  E? seen;
}

mixin Kept<E, L extends List<E>> on Seen<E> {}

class Words extends IterableBase<String> with Seen {
  @override
  Iterator<String> get iterator => const <String>[].iterator;
}

// The same class above with different top types.
abstract class Anything implements List<dynamic> {}

abstract class Merged implements List<Object?>, Anything {}

// What members have from the ones above.
abstract class Above<T> {
  T first(T value, {required List<T> others});
  R apply<R>(R Function(T) function, [int count = 1]);
  T get value;
  set value(T next);
  num get size;
}

abstract class Wider {
  Object get size;
}

class Below<X> extends Above<X?> implements Wider {
  @override
  first(value, {required others, extra}) => value;
  @override
  apply<S>(function, [count = 1]) => function(null);
  @override
  var value;
  @override
  int get size => 0;
  operator []=(int index, X value) {}
  set plain(value) {}
  method(untyped) => untyped;
}

// Constructors.
class Base(final int first, {final String? named, required this.other}) {
  final List<int> other;
  new positional(int first, [List<int> other = const []])
    : this(first, other: other);
}

class Derived extends Base {
  Derived(super.first, {super.named, required super.other, int? more});
  Derived.positional(int extra, int super.first, [super.other])
    : super.positional();
  factory Derived.other(int first) = Derived.positional2;
  Derived.positional2(int first) : super.positional(first);
}

class Hidden({required final int _secret}) {
  int get secret => _secret;
}

enum Weight<T extends num> implements Comparable<Weight> {
  light<int>(1),
  heavy<double>(2.5);

  final T value;
  const Weight(this.value);

  @override
  int compareTo(other) => value.compareTo(other.value);
}

extension type const Meters(int value) implements int {
  Meters.of(String text) : value = text.length;
  Meters twice() => Meters(value * 2);
}

extension Doubled<T> on List<T> {
  List<T> get doubled => [...this, ...this];
}

void function(int callback(String text)?, {void other<T>(T value)?}) {}
