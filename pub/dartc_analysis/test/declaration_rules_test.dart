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

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L3026-L3196)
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
class Square extends Shape { //! 'scale' is not implemented
  int area = 1;
}
abstract class Narrow extends Shape {
  void scale(int by); //! 'scale' has type void Function(int), but the supertype needs void Function(num)
}
abstract class Other extends Shape {
  void set(String value) {} //! 'set' has another type for a covariant parameter than the supertype
}
class Sized {
  void set(int value) {}
}
abstract class Loose extends Sized {
  void set(covariant num value);
}
abstract class Taker {
  void set(Object value);
}
class Joined extends Loose implements Taker {}
abstract class Below extends Joined {
  void set(int value);
}
class Apart extends Sized implements Taker {} //! 'set' has type void Function(int), but the supertype needs void Function(Object)
class Wide {
  num size = 0;
}
class Slim extends Wide {
  covariant int size = 1;
}
class Slimmer extends Wide {
  int size = 1; //! 'size' has type int, but the supertype needs num
}
class Proxy implements Shape {
  dynamic noSuchMethod(Invocation invocation) => null;
}
class Both {
  void run() {}
  set run(int value) {} //! 'run' is a method and a setter
}
class Named {
  Named.of(); //! 'of' is also a static member
  static void of() {}
}
class Own<T> { //! 'T' is also the name of a type parameter
  int? T;
}
class Self {
  void Self2() {}
  int get hash => 1;
  static int hashCode = 1; //! 'hashCode' is static and an instance member
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/class-modifiers/feature-specification.md#L663-L893)
void _testSupertypes() => expectRules('''
base class Base {}
class Open extends Base {} //! must be base, final or sealed, because 'Base' is
final class Closed extends Base {}
class Number implements int {} //! a final class cannot be a supertype in another library
class Texts extends Iterable<String> //! 'iterator' is not implemented
    {}
class Twice implements Comparable<int>, Comparable<int> { //! already a supertype of this class
  int compareTo(int other) => 0;
}
class Taking<T> implements Comparable<void Function(T)> { //! type parameter 'T' is not allowed in this position of a supertype
  int compareTo(void Function(T) other) => 0;
}
mixin Walking {}
class Dog extends Walking {} //! a mixin cannot be extended
class Plain {}
class Mixed with Plain {} //! class is not a mixin
extension type Id(int value) {}
class Ids implements Id {} //! an extension type cannot be a supertype of a class
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.17/enhanced-enums/feature-specification.md#L141-L170)
void _testMixins() => expectRules('''
class Animal { void eat() {} }
mixin Hunting on Animal {}
class Cat extends Animal with Hunting {}
class Trap with Hunting {} //! mixin needs a superclass that implements Animal
abstract class Says { int say(covariant Object x); }
mixin Speaking { int say(int x) => x; }
class Loud extends Says with Speaking {}
mixin Counting { int count = 0; }
mixin class Small { const Small(); }
mixin class Large {
  Large(int size); //! a mixin class can only have trivial constructors
}
enum Color { red, green }
enum Level with Counting { low } //! an enum cannot mix in fields
enum Place {
  first;
  int get index => 1; //! an enum cannot override 'index'
}
abstract interface class Counted { int get count; }
mixin class Named = Object with Counting;
mixin class Renamed = Object with Named;
class Counter with Renamed implements Counted {}
enum Size with Renamed { small } //! an enum cannot mix in fields
mixin class Two = Object with Counting, Named; //! a mixin class must extend Object
class Made implements Enum {} //! only an enum or an abstract class can implement Enum
class Tint extends Color {} //! an enum cannot be a supertype
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L4174-L4882)
void _testConstructors() => expectRules('''
class Point {
  final int x, y;
  Point(this.x, this.y);
  Point.right(this.x); //! final field 'y' is not initialized
  Point.same(int by) : x = by, y = by;
  Point.twice(this.x) : x = 1, y = 2; //! field is already initialized
  Point.zero() : this(0, 0);
  Point.loop() : this.pool(); //! constructor redirects to itself
  Point.pool() : this.loop(); //! constructor redirects to itself
  Point.done() : this(0, 0) {} //! a redirecting constructor cannot have other initializers
  factory Point.made() = Fixed;
  factory Point.wrong() = Object; //! expected Point Function(), found Object Function()
  factory Point.missing(); //! a factory must return a value
}
class Fixed implements Point {
  final int x = 1, y = 1;
  Fixed();
  const Fixed.constant() {} //! a const constructor cannot have a body
}
class Counter {
  int count = 0;
  const Counter(); //! a class with a const constructor can only have final fields
}
class Lazy {
  late final int size; //! a class with a const constructor cannot have a late final field
  const Lazy();
}
class const Header(final int x) {
  new other() : this(1);
  new none(); //! must redirect to the primary constructor
}
abstract class Parent {
  Parent.named(int size);
  factory Parent() = Parent.named2; //! no constructor 'named2'
}
class Child extends Parent {
  Child() : super.named(1);
  Child.implicit(); //! superclass constructor is a factory
  Child.absent(super.size)
    : super.absent(); //! superclass has no constructor 'absent'
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.12/nnbd/feature-specification.md#L552-L572)
void _testFields() => expectRules('''
int top; //! variable needs an initial value
late int later;
int? none;
class Fields {
  int size; //! final field 'size' is not initialized
}
class Hidden {
  int own = 1;
  late int twice = this.own * 2;
  int copy = this.own; //! no 'this' here
  const int size = 1; //! a const field must be static
}
extension type Id(int value) {
  int other = 1; //! instance fields are not allowed here
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L3281-L3340)
void _testFunctions() => expectRules('''
class Vector {
  Vector operator +(Vector other) => other;
  Vector operator -() => this;
  Vector operator *(int a, int b) => this; //! operator needs 1 parameter
  Vector operator ~() => this;
  int operator []=(int at, int to) => 1; //! return type must be void
  int set size(int value) => 1; //! return type must be void
  static Vector get one => this; //! no 'this' here
  void sameName(int a, int a) {} //! name is already declared
  void fromCaller({int? _size}) {} //! a named parameter cannot be private
}
void declared(covariant int a) {} //! 'covariant' is only allowed on instance members
void body(); //! missing function body
void given(int a, {required int b, int? c}) {}
void calls() {
  given(1, b: 2);
}
void missing() => given(1); //! missing argument 'b'
void surplus() => given(1, b: 1, d: 1); //! no parameter with this name
int wrong() => 'text'; //! expected int, found String
int early() {
  int value;
  return value; //! not assigned yet
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L19555-L19609)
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
  break; //! no loop or label to jump to
}
void hidden(int value) {
  here:
  while (true) {
    switch (value) {
      here:
      case 1:
        break here; //! no label 'here' around this
      case 2:
        continue here;
    }
    break here;
  }
}
void unknown() {
  while (true) {
    continue here; //! no label 'here' around this
  }
}
void across(List<int> values) {
  for (final _ in values) {
    values.forEach((value) {
      break; //! no loop or label to jump to
    });
  }
}
Iterable<int> all() sync* {
  yield 1;
  return 2; //! cannot return a value here
}
void again() {
  try {} catch (_) { rethrow; }
  rethrow; //! 'rethrow' is only allowed in a catch clause
}
''');
