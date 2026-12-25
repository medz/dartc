import 'package:test/test.dart';

import 'support/snippets.dart';

void main() {
  test('libraries', _testLibraries);
  test('members of instances', _testInstances);
  test('members above', _testAbove);
  test('constructors', _testConstructors);
  test('extensions', _testExtensions);
  test('variables that are set once', _testFinal);
}

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L20230-L20310)
void _testLibraries() {
  expectRules('''
import 'dart:math' as math;
import 'dart:math' deferred as later;
import 'dart:async' as later; //! What is loaded later has a prefix of its own.
void main() {}
''');
  expectRules('''
import 'dart:math' as math; //! This prefix is the name of a declaration.
int math = 1;
''');
  expectRules("int main = 1; //! 'main' is a function.");
}

void _testInstances() => expectRules('''
class Box<T> {
  int size = 1;
  int twice = size * 2; //! 'size' is not declared for this place.
  late int more = size * 2;
  static int first() => size; //! 'size' is not declared for this place.
  static T? value; //! There is no instance here that says which one.
  static Type type() => T; //! There is no instance here that says which one.
  Box();
  Box.of() : twice = size; //! 'size' is not declared for this place.
  factory Box.made() => Box<T>().._set(size); //! 'size' is not declared for this place.
  void _set(int value) {}
}
int outside() => size; //! 'size' is not declared for this place.
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15470-L15500)
void _testAbove() => expectRules('''
abstract class Shape {
  num get area;
  void draw() {}
}
class Circle extends Shape {
  num get area => super.area; //! 'area' has no body above.
  void draw() => super.draw();
  num get other => super.other; //! There is no member 'other' above.
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L4028-L4040)
void _testConstructors() => expectRules('''
class Named {
  Named.of();
}
class Below extends Named {} //! This needs a constructor, for the one above.
class Many {
  int? some;
  int one = 1;
  Many(int this.some);
  Many.of(int? this.one); //! The type of the field does not have all of these.
}
abstract class Shape {
  Shape();
  factory Shape.of() => throw '';
}
final made = Shape.of;
final tornOff = Shape.new; //! There are no instances of this abstract class.
''');

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.7/static-extension-methods/feature-specification.md#L78-L89)
void _testExtensions() => expectRules('''
extension Numbers on int {
  int get twice => this * 2;
  static int one() => 1;
  String toString() => ''; //! 'toString' is a member of every object.
}
int twice() => Numbers(1).twice;
int text() => Numbers('').twice; //! A 'int' is wanted here, and not a 'String'.
int wrong() => Numbers(1).one(); //! The extension has no member 'one'.
class Called {
  int Function() get call => () => 1;
}
int called() => Called()(); //! This 'call' is no method.
''');

void _testFinal() => expectRules('''
void loop() {
  final int i;
  for (i in [1, 2]) {} //! This can only be set once.
}
void caught() {
  try {
  } catch (error) {
    error = ''; //! This can only be set once.
  }
}
void compared(_Own own) => own == ''; //! A '_Own?' is wanted here, and not a 'String'.
class _Own {
  bool operator ==(covariant _Own other) => true;
}
''');
