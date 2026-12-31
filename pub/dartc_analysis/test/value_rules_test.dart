import 'package:test/test.dart';

import 'support/snippets.dart';

void main() {
  test('extension types after null', _testAfterNull);
  test('bounds', _testBounds);
  test('void', _testVoid);
  test('returns', _testReturns);
  test('default values', _testDefaults);
  test('extension types', _testExtensionTypes);
  test('patterns', _testPatterns);
  test('functions in patterns', _testCalls);
  test('collections', _testCollections);
  test('type parameters after a test', _testParameters);
  test('late', _testLate);
  test('operators', _testOperators);
  test('type arguments of constructors', _testConstructors);
  test('assigned to a dynamic variable', _testDynamic);
  test('inferred type arguments', _testInferred);
  test('lower bounds', _testLowerBounds);
}

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L22858-L23024)
void _testBounds() {
  expectRules(
    'class Own<T extends T> {} //! a type parameter cannot be its own bound',
  );
  expectRules('''
class Few<T extends num> {}
Few<String>? texts; //! type argument does not match its bound
class Below extends Few<String> {} //! type argument does not match its bound
Few<T> make<T extends num>() => Few();
Few<T> other<T>() => throw ''; //! type argument does not match its bound
void right() => make<int>();
void wrong() => make<String>(); //! type argument String does not match its bound num
void inferred() {
  Few<String> texts = Few(); //! type argument does not match its bound
}
''');
  _testAliases();
}

/// An alias has an extreme type for a type parameter only in one direction, so
/// what it stands for does not tell whether a type that has it is allowed.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/archive/feature-specifications/instantiate-to-bound.md#L189-L268)
void _testAliases() => expectRules('''
typedef Give<T> = T Function();
typedef Take<T> = void Function(T);
typedef Both<T> = T Function(T);
class Gives<T extends Give<Gives<T>>> {}
class Takes<T extends Take<Takes<T>>> {}
class Boths<T extends Both<Boths<T>>> {}
Gives? gives;
Takes? takes;
Boths? boths; //! type argument does not match its bound
typedef Above<T extends Both<T>> = void Function(T);
Above? above; //! type argument does not match its bound
typedef First<T extends Both<int>> = T;
First? first;
class Num<T extends num, S extends Both<T>> {}
Num<num, Both<num>> made() => Num();
enum Good<T extends Give<T>> { one<Never>() }
enum Bad<T extends Both<T>> { one<Never>() } //! type argument of 'values' does not match its bound
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L578-L580)
void _testVoid() => expectRules('''
void nothing() {}
void call() => nothing();
void variable() {
  final one = nothing();
}
void typed() {
  Object? two = nothing(); //! a void value cannot be used
}
void argument() {
  print(nothing()); //! a void value cannot be used
}
void condition() {
  if (nothing()) {} //! a void value cannot be used
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L19312-L19402)
void _testReturns() => expectRules('''
int one() {} //! missing return of int
int two() {
  return; //! expected a value of type int
}
void three() {
  return 1; //! cannot return a value here
}
int? four() {}
Future<int> five() async => 1;
Future<int> six() async {
  return ''; //! expected FutureOr<int>, found String
}
int seven() sync* {} //! an async or generator function cannot return int
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L2057-L2086)
void _testDefaults() => expectRules('''
void one([int a]) {} //! type int needs a default value
void two({int a}) {} //! type int needs a default value
void three({required int a, int? b, int c = 1}) {}
void values([
  List<int> a = const [],
  (int, int) b = (1, 2),
  List<int> c = [], //! not a constant expression
]) {}
abstract class Four {
  void five([int a]);
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.3/extension-types/feature-specification.md#L748-L971)
void _testExtensionTypes() => expectRules('''
extension type One(One value) {} //! representation type depends on itself
extension type Two<T>(void Function(T) value) {} //! type parameter is not allowed in this position
extension type Three(int value) {
  int get hashCode => 1; //! every object already has a member with this name
}
extension type Four(int value) implements String {} //! representation type is not a String
extension type Five(int value) implements int {}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/feature-specification.md#L2358-L2440)
void _testPatterns() => expectRules('''
void guarded(Object value) {
  var other = false;
  switch (value) {
    case bool a when a = true: //! a guard cannot assign to this
      print(a);
    case bool a when (() {
      var a = true;
      return a = other = false;
    })():
      a = false;
  }
  if (value case final bool a || (final bool a, _) when other = a) print(a);
  if (value case (int a, _) when a++ > 1) print(a); //! a guard cannot assign to this
}
void right() {
  final (int a, int b) = (1, 2);
}
void type() {
  final (int a, int b) = (1, ''); //! expected int, found String
}
void either(Object value) {
  if (value case int a || String b) {} //! 'a' is not declared on both sides
}
void both(Object value) {
  if (value case int a || (int a, _)) {}
}
void shared(Object value) {
  switch (value) {
    case int a:
    case (int a, _):
      print(a);
  }
}
void unlike(Object value) {
  switch (value) {
    case int a:
    case String a:
      print(a); //! not declared by all cases that share this body
  }
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.3/unified-collections/feature-specification.md#L560-L860)
void _testCollections() => expectRules('''
void right(List<int>? some) => print([...?some, ...some!]);
void empty(List<int>? some) => print([...some]); //! may be null
void mixed(List<int> some) => print({...some, ...{1: 2}}); //! could be a set or a map
void entry() => print([1: 2]); //! an entry can only be in a map
void entryOfSet() => print(<int>{1: 2}); //! an entry can only be in a map
void three() => print(<int, int, int>{}); //! wrong number of type arguments
void number() => print([...1]); //! cannot spread this
void otherwise(Map<String, int>? some) {
  Map<String, int> all = {'a': 1, ...some ?? {}}.kept;
  List<int> list = [1, ...?some?.values, ...some?.values ?? []].kept;
  Set<dynamic> set = {1, ...{}}.kept;
}
extension<T> on T {
  T get kept => this;
}
''');

/// An extension type can be a subtype of `Object?` only, so a test for it says
/// more than one for null.
/// [Promotion](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/flow-analysis.md#L180-L196)
void _testAfterNull() => expectRules(r'''
extension type Id(int value) {}
int read(Id? id) => switch (id) {
  null => 0,
  Id() => id.value,
};
int early(Id? id) => id.value; //! no member 'value' on Id?
''');

/// A test tells as much of a value of a type parameter that can be null.
void _testParameters() => expectRules('''
int length<T>(T? value) => value is List ? value.length : 0;
T first<T>(T? value, T other) => value is int ? value : other;
''');

void _testLate() => expectRules('''
Future<int> soon() async => 1;
void variable() async {
  late final one = await soon(); //! 'await' is not allowed in the initializer of a late variable
}
void loop() {
  for (late int i = 0; i < 1; i++) {} //! a loop variable cannot be late
}
''');

/// A variable is only promoted to a type below the one it has.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/flow-analysis.md#L172-L196)
void _testDynamic() => expectRules('''
T same<T>(Object? value) => value as T;
T bounded<T extends Object?>(Object? value) => value as T;
void arguments(
  T Function<T>(int) free,
  T Function<T extends Object?>(int) bound,
) {
  free(1).length;
  bound(1).length; //! no member 'length' on Object?
  same(1).length;
  bounded(1).length; //! no member 'length' on Object?
  (1 > 2 ? same : bounded)(1);
  free = bound;
  bound = free;
}
void less<T, U extends T>() {}
void more<T, U extends Object>() {}
void joined(bool flag) {
  final either = flag ? less : more;
  either.call;
}
void use<R>(void Function(R Function<T extends Object?>()) f) {}
void used() => use((g) {
  Object? Function<T extends Object?>() h = g;
});
abstract class Bound {
  T make<T extends Object?>();
}
abstract class Top {
  T make<T extends dynamic>();
}
abstract class Both implements Bound, Top {}
abstract class Other implements Top, Bound {}
void merged(Both one, Other other) {
  one.make().length; //! no member 'length' on Object?
  other.make().length; //! no member 'length' on Object?
}
abstract class Outer<S> {
  T make<T extends S>();
  T other<T extends S?>();
  T free<T>();
}
void substituted(Outer<Object?> one, Outer<Object> two) {
  one.make().length; //! no member 'length' on Object?
  one.other().length; //! no member 'length' on Object?
  two.other().length; //! no member 'length' on Object?
  one.make<int>().isEven;
  one.free().length;
  T Function<T>() free = one.make;
  free = one.free;
}
typedef Maker<S> = T Function<T extends S>();
void named(Maker<Object?> make) {
  make().length; //! no member 'length' on Object?
}
void dynamics(dynamic value, Object? other) {
  if (value is Object?) {}
  value = other;
  value.length;
  if (value is int) {}
  value = 1;
  value.length; //! no member 'length' on int
}
''');

/// Only a value that is written there gives its method `call`, not a part of
/// one that is taken apart.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/feature-specification.md#L1739-L1751)
void _testCalls() => expectRules('''
class Next {
  int call(int value) => value + 1;
}
void written(Next next) {
  var (int Function(int) a) = next;
  (a) = next;
  var (int Function(int) b, [Function c]) = (next, [next]);
  for (var (int Function(int) d) in [next]) {}
}
void taken((Next,) record, List<Next> list) {
  var (int Function(int) a,) = record; //! expected int Function(int), found Next
  var [Function b] = list; //! expected Function, found Next
  for (var (int Function(int) c) in list) {} //! expected int Function(int), found Next
}
class Text {
  String call(String text) => text;
}
void widened(Function function) {
  if (function is int Function(int)) {
    (function) = Text();
    function(1);
  }
}
void assigned((Next,) record, int Function(int) a) {
  (a,) = record; //! expected int Function(int), found Next
}
''');

/// `++` gives the operator an int, whatever that takes. An extension type can
/// have operators of its own instead of those of a number.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L17013-L17036)
void _testOperators() {
  expectRules('''
class Text {
  Text operator +(String other) => this;
  Text operator -(double other) => this;
}
void change(Text text) {
  text++; //! expected String, found int
  text--; //! expected double, found int
}
extension type Money(int cents) implements int {
  Money operator *(Money other) => Money(cents * other.cents);
  Money remainder(Money other) => other;
}
Money product(Money a, Money b) => a * b;
Money rest(Money a, Money b) => a.remainder(b);
int sum(Money a, Money b) => a + b;
Money wrong(Money a, Money b) => a + b; //! expected Money, found int
''');
}

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.15/constructor-tearoffs/feature-specification.md#L324)
void _testConstructors() {
  expectRules('''
class Box<T> {
  Box();
  Box.of(T value);
  static T same<T>(T value) => value;
}
final right = (Box<int>.new, Box<int>.of(1), Box.same<int>, Box.same<int>(1));
Box<int> made = Box.new<int>(); //! type arguments go behind the class, not its constructor
Box<int> other = .of<int>(1); //! type arguments go behind the class, not its constructor
final torn = Box.of<int>; //! type arguments go behind the class, not its constructor
''');
}

/// What an extension is for has type arguments within their bounds. That a
/// type parameter is promoted is said of a value, not in a type argument.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L1390-L1392)
void _testInferred() {
  expectRules('''
void numbers<T extends num>(T value) {}
void any<T>(T value) {}
void own() {
  void Function(int) one = numbers;
  void Function(String) two = numbers; //! expected void Function(String), found void Function<A extends num>(A)
  void Function(String) three = any;
  one(1);
  two('');
  three('');
}
void generators() {
  final made = () sync* {
    yield 1;
    return;
  };
  final Iterable<int> values = made();
  values.length;
}
typedef Takes<T> = void Function(T);
typedef OfTakes<T extends void Function(T)> = T Function();
void bounded<N extends Never>() {
  OfTakes<Takes<Never>>? one;
  OfTakes<Takes<N>>? two;
  print('\$one\$two');
}
''');
  expectRules('''
class Shape {}
class Box<T> extends Shape {}
class Full<T> extends Box<T> {}
class Open<T> extends Box<T> {}
extension Pair<B extends Box<Never>> on (B, B) {
  int get size => 2;
}
int right((Full<Never>, Full<Never>) pair) => pair.size;
int wrong<X extends Never>((Full<Never>, Open<X>) pair) => pair.size; //! no member 'size' on (Full<Never>, Open<X>)
extension Own<T> on T {
  T get own => this;
}
T same<T>(T value) => value;
T number<T extends int>(T value) => value;
void two<T extends U, U extends num>(T a, U b) {}
U above<T extends U, U>(T a, U b) => b;
U below<U, T extends U>(U a, T b) => a;
T alone<U, T extends U>(T a) => a;
void pair<U, V, T extends (U, V)>(T a, V b) {}
void take<U extends num, T extends U>(T value) {}
void call<U extends num, T extends U>(T a, void Function(T) b) {}
void records<X extends (Object?, Object?)>(X x) {
  if (x is (int, int)) pair(x, 0);
}
void promoted<X>(X x) {
  if (x is int) {
    int a = x;
    int b = number(x);
    int c = x.own; //! expected int, found X
    var d = same(x);
    int e = d; //! expected int, found X
    List<X> f = [x];
    two(x, 0);
    two(x, x);
    take(x);
    call(x, (value) => value.isEven);
    X g = above(x, x);
    g = below(x, x);
    var z = alone(x);
    g = z;
    int h = above(x, 0);
  }
}
''');
}

/// `FutureOr<Object>` is less than `Object`, so it is what both take. Of a type
/// without values and one with null alone, it is the first.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/upper-lower-bounds.md#L242-L278)
void _testLowerBounds() {
  expectRules('''
import 'dart:async';
Future<T> later<T>() => throw '';
void lower(void Function(FutureOr<Object>) a, void Function(Object) b, bool c) {
  var both = c ? a : b;
  both = (value) {
    int text = value = later(); //! expected int, found Future<Object>
  };
}
void nothing<X extends Never, Y extends Null>(
  void Function(X?) a,
  void Function(Y) b,
  bool c,
) {
  int both = c ? a : b; //! expected int, found void Function(X)
}
''');
}
