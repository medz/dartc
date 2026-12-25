import 'package:test/test.dart';

import 'support/snippets.dart';

void main() {
  test('members', _testMembers);
  test('supertypes', _testSupertypes);
  test('mixins and enums', _testMixins);
  test('constructors', _testConstructors);
  test('fields', _testFields);
  test('functions', _testFunctions);
  test('jumps', _testJumps);
}

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L3024-L3194)
void _testMembers() => expectRules('''
abstract class Shape {
  num get area;
  void scale(num by);
  void set(covariant num value) {}
}
class Circle extends Shape {
  double get area => 1;
  void scale(Object by, [int? times]) {}
  void set(int value) {}
}
class Square extends Shape { //! 'scale' is not implemented here.
  int area = 1;
}
abstract class Narrow extends Shape {
  void scale(int by); //! 'scale' is a 'void Function(int)', and has to be a 'void Function(num)' as above.
}
abstract class Other extends Shape {
  void set(String value) {} //! 'set' has another type for a parameter than above.
}
class Proxy implements Shape {
  dynamic noSuchMethod(Invocation invocation) => null;
}
class Both {
  void run() {}
  set run(int value) {} //! 'run' is a method and a setter.
}
class Named {
  Named.of(); //! 'of' is a static member, too.
  static void of() {}
}
class Own<T> { //! 'T' is the name of a type parameter, too.
  int? T;
}
class Self {
  void Self2() {}
  int get hash => 1;
  static int hashCode = 1; //! 'hashCode' is static and a member of the instances.
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/class-modifiers/feature-specification.md#L663-L893)
void _testSupertypes() => expectRules('''
base class Base {}
class Open extends Base {} //! This has to be base, final or sealed, as 'Base' above is.
final class Closed extends Base {}
class Number implements int {} //! This is final in another library.
class Texts extends Iterable<String> //! 'iterator' is not implemented here.
    {}
class Twice implements Comparable<int>, Comparable<int> { //! This is already above the class.
  int compareTo(int other) => 0;
}
class Taking<T> implements Comparable<void Function(T)> { //! 'T' is behind a parameter here.
  int compareTo(void Function(T) other) => 0;
}
mixin Walking {}
class Dog extends Walking {} //! A mixin can not be extended.
class Plain {}
class Mixed with Plain {} //! This class is no mixin.
extension type Id(int value) {}
class Ids implements Id {} //! An extension type can not be above a class.
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.17/enhanced-enums/feature-specification.md#L141-L170)
void _testMixins() => expectRules('''
class Animal { void eat() {} }
mixin Hunting on Animal {}
class Cat extends Animal with Hunting {}
class Trap with Hunting {} //! This mixin is on 'Animal', which is not here.
mixin Counting { int count = 0; }
mixin class Small { const Small(); }
mixin class Large {
  Large(int size); //! A constructor of a mixin class does nothing.
}
enum Color { red, green }
enum Level with Counting { low } //! A mixin of an enum has no fields.
enum Place {
  first;
  int get index => 1; //! The 'index' of an enum can not be another one.
}
class Made implements Enum {} //! Only an enum or an abstract class is an Enum.
class Tint extends Color {} //! An enum can not be above another class.
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4172-L4880)
void _testConstructors() => expectRules('''
class Point {
  final int x, y;
  Point(this.x, this.y);
  Point.right(this.x); //! 'y' has no value here.
  Point.same(int by) : x = by, y = by;
  Point.twice(this.x) : x = 1, y = 2; //! This is set already.
  Point.zero() : this(0, 0);
  Point.loop() : this.pool(); //! This calls itself.
  Point.pool() : this.loop(); //! This calls itself.
  Point.done() : this(0, 0) {} //! Another constructor does all.
  factory Point.made() = Fixed;
  factory Point.wrong() = Object; //! This is a 'Object Function()', and has to be a 'Point Function()'.
  factory Point.missing(); //! This has to return something.
}
class Fixed implements Point {
  final int x = 1, y = 1;
  Fixed();
  const Fixed.constant() {} //! A constant one has no body.
}
class Counter {
  int count = 0;
  const Counter(); //! A constant has no fields that can be set later.
}
class const Header(final int x) {
  new other() : this(1);
  new none(); //! This has to call the constructor in the header with this().
}
abstract class Parent {
  Parent.named(int size);
  factory Parent() = Parent.named2; //! There is no constructor 'named2'.
}
class Child extends Parent {
  Child() : super.named(1);
  Child.implicit(); //! The constructor above is a factory.
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.12/nnbd/feature-specification.md#L552-L572)
void _testFields() => expectRules('''
int top; //! This variable needs a value.
late int later;
int? none;
class Fields {
  int size; //! 'size' has no value here.
}
class Hidden {
  int own = 1;
  late int twice = this.own * 2;
  int copy = this.own; //! There is no 'this' here.
  const int size = 1; //! A constant is static in a class.
}
extension type Id(int value) {
  int other = 1; //! There is no place for a field here.
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L3279-L3338)
void _testFunctions() => expectRules('''
class Vector {
  Vector operator +(Vector other) => other;
  Vector operator -() => this;
  Vector operator *(int a, int b) => this; //! Parameters that this operator has: 1.
  Vector operator ~() => this;
  int operator []=(int at, int to) => 1; //! This returns nothing, so its type is 'void'.
  int set size(int value) => 1; //! This returns nothing, so its type is 'void'.
  static Vector get one => this; //! There is no 'this' here.
  void sameName(int a, int a) {} //! This name is already declared here.
  void fromCaller({int? _size}) {} //! Callers can not give a private name.
}
void declared(covariant int a) {} //! This is not called for an instance.
void body(); //! This function has no body.
void given(int a, {required int b, int? c}) {}
void calls() {
  given(1, b: 2);
}
void missing() => given(1); //! The argument 'b' is missing here.
void surplus() => given(1, b: 1, d: 1); //! There is no parameter with this name.
int wrong() => 'text'; //! A 'int' is wanted here, and not a 'String'.
int early() {
  int value;
  return value; //! This has no value here.
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19553-L19607)
void _testJumps() => expectRules('''
void loops(List<int> values) {
  outer:
  for (final a in values) {
    while (a > 1) {
      if (a > 2) continue outer;
      if (a > 3) break;
      break outer;
    }
  }
  switch (values.length) {
    one:
    case 1:
      break;
    case 2:
      continue one;
  }
}
void outside() {
  break; //! There is nothing around this to go on with.
}
void unknown() {
  while (true) {
    continue here; //! There is no 'here' around this.
  }
}
void across(List<int> values) {
  for (final _ in values) {
    values.forEach((value) {
      break; //! There is nothing around this to go on with.
    });
  }
}
Iterable<int> all() sync* {
  yield 1;
  return 2; //! Nothing can be returned here.
}
void again() {
  try {} catch (_) { rethrow; }
  rethrow; //! Nothing is caught here.
}
''');
