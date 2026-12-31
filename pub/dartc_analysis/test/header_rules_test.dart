import 'package:test/test.dart';

import 'support/snippets.dart';

void main() {
  test('constructors in headers', _testHeaders);
  test('types of declaring parameters', _testDeclared);
  test('parameters of constructors', _testParameters);
  test('mixins', _testMixins);
  test('types of mixins', _testMixinTypes);
  test('enums', _testEnums);
  test('extension types', _testExtensionTypes);
  test('fields that are given by noSuchMethod', _testForwarded);
  test('calls', _testCalls);
  test('patterns', _testPatterns);
  test('labels', _testLabels);
}

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.13/primary-constructors/feature-specification.md#L892-L899)
void _testHeaders() => expectRules('''
class One(var int a, int b) {
  int c = (a = 1); //! a final variable can only be assigned once
  int d = b++; //! a final variable can only be assigned once
  late int e = a = 1;
}
class Two(int a) {
  final int b;
  this : b = a++; //! a final variable can only be assigned once
}
class Three(int a) {
  this {
    a = 1;
  }
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.13/primary-constructors/feature-specification.md#L945-L958)
void _testDeclared() => expectRules('''
class One(final a, var b);
class Two([final a = 1, var b = null]);
extension type Three(a) {
  void call() => a.other; //! no member 'other' on Object?
}
void one(One value) => value.a.other; //! no member 'other' on Object?
int two(Two value) => value.a;
void three(Two value) => value.b.other; //! no member 'other' on Object?
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.12/private-named-parameters/feature-specification.md#L395-L461)
void _testParameters() => expectRules(r'''
class Above(int a);
class One extends Above {
  final int b;
  One(super.a) : b = a++; //! a final variable can only be assigned once
}
class Two {
  final int _a;
  Two(int a, {required this._a}); //! name is already declared
}
class Dollar {
  final int _$, _$two;
  Dollar({required this._$, required this._$two});
}
class Digit {
  final int _1;
  Digit({required this._1}); //! a named parameter cannot be private
}
class Three(int a, {required final int _a}); //! name is already declared
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L6096-L6111)
void _testMixins() => expectRules('''
class Of<T> {}
mixin On<T> on Of<T> {}
class Inferred extends Of<int> with On {}
abstract class Above {
  int get a;
  set b(int value) {}
  int operator [](int index);
}
mixin One on Above {
  int one() => super.a;
}
mixin Two on Above {
  void two() => super.b = 1;
}
mixin Three on Above {
  int three() => super[0];
}
mixin Gives on Above {
  int get a => 1;
}
abstract class A = Above with One; //! mixin calls an abstract super member
abstract class B = Above with Two;
abstract class C = Above with Three; //! mixin calls an abstract super member
abstract class D = Above with Gives, One;
mixin class Trivial();
mixin class Other() { //! a mixin class can only have trivial constructors
  this {}
}
mixin class Third(int a); //! a mixin class can only have trivial constructors
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/archive/feature-specifications/mixin-inference.md#L69-L139)
void _testMixinTypes() {
  for (final code in const [
    'mixin A<T> implements Of<T> {} class B extends Of<int> with A {}',
    'mixin A<T> on Of<T> {} mixin B on Of<int>, A {}',
  ]) {
    expectRules('''
class Of<T> {}
$code //! implements one class with two different types
''');
  }
}

void _testEnums() => expectRules('''
enum One {
  a, b.other(); //! an enum value cannot call a factory
  const One();
  factory One.other() => a;
}
enum Two<T> {
  a<int>(), b<String>();
  const Two();
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.3/extension-types/feature-specification.md#L748-L971)
void _testExtensionTypes() => expectRules('''
class HasField {
  int? _value;
}
abstract class HasGetter {
  int? get _given;
}
extension type Shown(int? _value) {
  bool get isEven => _value != null && _value.isEven;
}
bool isEven(HasGetter value) => value._given != null && value._given.isEven;
bool isOdd(HasField value) => value._value != null && value._value.isOdd; //! no member 'isOdd' on int?
class A {
  void m(int a) {}
}
class B {
  void m(double a) {}
}
class C implements A, B {
  void m(num a) {}
}
extension type One(C c) implements A, B {} //! supertypes disagree about 'm'
extension type Two(C c) implements A, B {
  void m(num a) {}
}
''');

/// The field could have another value each time.
void _testForwarded() => expectRules('''
class One {
  final int? _a = 1, _b = 1;
  void one() {
    if (_a != null) _a.isOdd; //! no member 'isOdd' on int?
  }
  void two() {
    if (_b != null) _b.isOdd;
  }
}
class Two {
  int? get _a;
  @override
  Object? noSuchMethod(Invocation invocation) => null;
}
''');

void _testCalls() => expectRules('''
class One<T> {
  static void of() {}
  One.make();
}
typedef Other<T> = One<T>;
extension Reads on One {
  int operator [](int index) => 1;
}
void one() => One.of();
void two() => One<int>.of; //! type arguments are not allowed before a static member
void three() => Other<int>.of; //! type arguments are not allowed before a static member
void four() => One<int>.make();
void five((void Function(),) a, ({void Function() call}) b) {
  b(); //! 'call' is not a method
}
void six(One a) {
  Reads(a)[0] = 1; //! extension has no such setter
}
void seven() {
  var One = 1;
  new One(); //! expected a class
}
void eight() sync* {} //! a generator cannot return void
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/feature-specification.md#L1753-L1890)
void _testPatterns() => expectRules('''
class Odd {
  int operator <(int other) => 1;
}
void one(Odd odd) {
  if (odd case < 1) {} //! operator does not return bool
}
void two(num a) {
  a as int;
  [a] = [0.5]; //! expected int, found double
}
void three(num a) {
  a as int;
  (a,) = (0.5,);
}
''');

void _testLabels() => expectRules('''
void one(int a) {
  switch (a) {
    b:
    case 1:
    b: //! duplicate label
    case 2:
  }
}
void two(int a) {
  int c;
  switch (a) {
    b:
    case _ when (c = 1) > 0:
  }
  c; //! may not be assigned yet
}
''');
