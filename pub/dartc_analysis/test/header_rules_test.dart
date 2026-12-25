import 'package:test/test.dart';

import 'support/snippets.dart';

void main() {
  test('constructors in headers', _testHeaders);
  test('types of declaring parameters', _testDeclared);
  test('parameters of constructors', _testParameters);
  test('mixins', _testMixins);
  test('enums', _testEnums);
  test('extension types', _testExtensionTypes);
  test('fields that are given by noSuchMethod', _testForwarded);
  test('calls', _testCalls);
  test('patterns', _testPatterns);
  test('labels', _testLabels);
}

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.13/primary-constructors/feature-specification.md#L892-L899)
void _testHeaders() => expectRules('''
class One(var int a, int b) {
  int c = (a = 1); //! This can only be set once.
  int d = b++; //! This can only be set once.
  late int e = a = 1;
}
class Two(int a) {
  final int b;
  this : b = a++; //! This can only be set once.
}
class Three(int a) {
  this {
    a = 1;
  }
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.13/primary-constructors/feature-specification.md#L945-L958)
void _testDeclared() => expectRules('''
class One(final a, var b);
class Two([final a = 1, var b = null]);
extension type Three(a) {
  void call() => a.other; //! There is no member 'other'.
}
void one(One value) => value.a.other; //! There is no member 'other'.
int two(Two value) => value.a;
void three(Two value) => value.b.other; //! There is no member 'other'.
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.12/private-named-parameters/feature-specification.md#L395-L461)
void _testParameters() => expectRules('''
class Above(int a);
class One extends Above {
  final int b;
  One(super.a) : b = a++; //! This can only be set once.
}
class Two {
  final int _a;
  Two(int a, {required this._a}); //! This name is already declared here.
}
class Three(int a, {required final int _a}); //! This name is already declared here.
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L6094-L6109)
void _testMixins() => expectRules('''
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
abstract class A = Above with One; //! A mixin calls what has no body above it.
abstract class B = Above with Two;
abstract class C = Above with Three; //! A mixin calls what has no body above it.
abstract class D = Above with Gives, One;
mixin class Trivial();
mixin class Other() { //! A constructor of a mixin class does nothing.
  this {}
}
mixin class Third(int a); //! A constructor of a mixin class does nothing.
''');

void _testEnums() => expectRules('''
enum One {
  a, b.other(); //! A factory makes no value of an enum.
  const One();
  factory One.other() => a;
}
enum Two<T> {
  a<int>(), b<String>();
  const Two();
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.3/extension-types/feature-specification.md#L748-L971)
void _testExtensionTypes() => expectRules('''
class A {
  void m(int a) {}
}
class B {
  void m(double a) {}
}
class C implements A, B {
  void m(num a) {}
}
extension type One(C c) implements A, B {} //! What is above this has no common type for 'm'.
extension type Two(C c) implements A, B {
  void m(num a) {}
}
''');

/// The field could have another value each time.
void _testForwarded() => expectRules('''
class One {
  final int? _a = 1, _b = 1;
  void one() {
    if (_a != null) _a.isOdd; //! There is no member 'isOdd'.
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
void two() => One<int>.of; //! A static member has no type arguments in front of it.
void three() => Other<int>.of; //! A static member has no type arguments in front of it.
void four() => One<int>.make();
void five((void Function(),) a, ({void Function() call}) b) {
  b(); //! This 'call' is no method.
}
void six(One a) {
  Reads(a)[0] = 1; //! The extension has nothing that sets this.
}
void seven() {
  var One = 1;
  new One(); //! A class has to be here.
}
void eight() sync* {} //! A generator returns something.
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/feature-specification.md#L1753-L1890)
void _testPatterns() => expectRules('''
class Odd {
  int operator <(int other) => 1;
}
void one(Odd odd) {
  if (odd case < 1) {} //! This operator does not tell yes or no.
}
void two(num a) {
  a as int;
  [a] = [0.5]; //! A 'int' is wanted here, and not a 'double'.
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
    b: //! Another case has this label.
    case 2:
  }
}
void two(int a) {
  int c;
  switch (a) {
    b:
    case _ when (c = 1) > 0:
  }
  c; //! This can have no value here.
}
''');
