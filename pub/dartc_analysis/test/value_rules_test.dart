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
  test('collections', _testCollections);
  test('type parameters after a test', _testParameters);
  test('late', _testLate);
}

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L22852-L23018)
void _testBounds() {
  expectRules('class Own<T extends T> {} //! This is its own bound.');
  expectRules('''
class Few<T extends num> {}
Few<String>? texts; //! A type argument is not below its bound.
class Below extends Few<String> {} //! A type argument is not below its bound.
Few<T> make<T extends num>() => Few();
Few<T> other<T>() => throw ''; //! A type argument is not below its bound.
void right() => make<int>();
void wrong() => make<String>(); //! The type argument 'String' is no 'num'.
void inferred() {
  Few<String> texts = Few(); //! A type argument is not below its bound.
}
''');
  _testAliases();
}

/// An alias has an extreme type for a type parameter only in one direction, so
/// what it stands for does not tell whether a type that has it is allowed.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/archive/feature-specifications/instantiate-to-bound.md#L189-L268)
void _testAliases() => expectRules('''
typedef Give<T> = T Function();
typedef Take<T> = void Function(T);
typedef Both<T> = T Function(T);
class Gives<T extends Give<Gives<T>>> {}
class Takes<T extends Take<Takes<T>>> {}
class Boths<T extends Both<Boths<T>>> {}
Gives? gives;
Takes? takes;
Boths? boths; //! A type argument is not below its bound.
typedef Above<T extends Both<T>> = void Function(T);
Above? above; //! A type argument is not below its bound.
typedef First<T extends Both<int>> = T;
First? first;
class Num<T extends num, S extends Both<T>> {}
Num<num, Both<num>> made() => Num();
enum Good<T extends Give<T>> { one<Never>() }
enum Bad<T extends Both<T>> { one<Never>() } //! The list of its values has no type.
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L578-L580)
void _testVoid() => expectRules('''
void nothing() {}
void call() => nothing();
void variable() {
  final one = nothing();
}
void typed() {
  Object? two = nothing(); //! This has no value to be used.
}
void argument() {
  print(nothing()); //! This has no value to be used.
}
void condition() {
  if (nothing()) {} //! This has no value to be used.
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19310-L19400)
void _testReturns() => expectRules('''
int one() {} //! The end returns no 'int'.
int two() {
  return; //! A 'int' has to be returned.
}
void three() {
  return 1; //! Nothing is to be returned here.
}
int? four() {}
Future<int> five() async => 1;
Future<int> six() async {
  return ''; //! A 'FutureOr<int>' is wanted here, and not a 'String'.
}
int seven() sync* {} //! This does not return a 'int'.
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L2055-L2084)
void _testDefaults() => expectRules('''
void one([int a]) {} //! A 'int' needs a default value.
void two({int a}) {} //! A 'int' needs a default value.
void three({required int a, int? b, int c = 1}) {}
abstract class Four {
  void five([int a]);
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.3/extension-types/feature-specification.md#L748-L971)
void _testExtensionTypes() => expectRules('''
extension type One(One value) {} //! This is a value of itself.
extension type Two<T>(void Function(T) value) {} //! A type parameter can not be used so here.
extension type Three(int value) {
  int get hashCode => 1; //! Every object has a member of this name.
}
extension type Four(int value) implements String {} //! The value is no 'String'.
extension type Five(int value) implements int {}
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L2358-L2440)
void _testPatterns() => expectRules('''
void right() {
  final (int a, int b) = (1, 2);
}
void type() {
  final (int a, int b) = (1, ''); //! A 'int' is wanted here, and not a 'String'.
}
void either(Object value) {
  if (value case int a || String b) {} //! This does not declare 'a', too.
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
      print(a); //! Not all cases before this have the same variable.
  }
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.3/unified-collections/feature-specification.md#L560-L860)
void _testCollections() => expectRules('''
void right(List<int>? some) => print([...?some, ...some!]);
void empty(List<int>? some) => print([...some]); //! This can be null.
void mixed(List<int> some) => print({...some, ...{1: 2}}); //! This could be a set or a map.
void entry() => print([1: 2]); //! An entry can only be in a map.
void entryOfSet() => print(<int>{1: 2}); //! An entry can only be in a map.
void three() => print(<int, int, int>{}); //! This has another number of type arguments.
void number() => print([...1]); //! This has no elements.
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
/// [Promotion](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/flow-analysis.md#L175-L191)
void _testAfterNull() => expectRules(r'''
extension type Id(int value) {}
int read(Id? id) => switch (id) {
  null => 0,
  Id() => id.value,
};
int early(Id? id) => id.value; //! There is no member 'value'.
''');

/// A test tells as much of a value of a type parameter that can be null.
void _testParameters() => expectRules('''
int length<T>(T? value) => value is List ? value.length : 0;
T first<T>(T? value, T other) => value is int ? value : other;
''');

void _testLate() => expectRules('''
Future<int> soon() async => 1;
void variable() async {
  late final one = await soon(); //! A late variable does not wait for its value.
}
void loop() {
  for (late int i = 0; i < 1; i++) {} //! The variable of a loop can not be late.
}
''');
