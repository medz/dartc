import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:test/test.dart';

import 'support/snippets.dart';

void main() {
  test('libraries', _testLibraries);
  test('imports of parts', _testParts);
  test('members of instances', _testInstances);
  test('members above', _testAbove);
  test('constructors', _testConstructors);
  test('extensions', _testExtensions);
  test('members that hide types', _testHidden);
  test('variables that are set once', _testFinal);
}

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L20232-L20312)
void _testLibraries() {
  expectRules('''
import 'dart:math' as math;
import 'dart:math' deferred as later;
import 'dart:async' as later; //! a deferred import needs its own prefix
void main() {}
''');
  expectRules('''
import 'dart:math' as math; //! prefix is already the name of a declaration
int math = 1;
''');
  expectRules('''
import dart/math as math;
import dart/none if (dart.library.io) dart/math deferred as later;
import dartc_syntax show Parser;
import dartc_analysis/src/ids;
final double most = math.max(1.5, 2);
Parser? parser;
DeclarationId? id;
''');
  expect(() => expectRules('import dart;'), throwsA(isA<ProgramFailure>()));
  expectRules("int main = 1; //! 'main' must be a function");
}

/// A prefix hides what is imported by the files above, and two files share one
/// only if none of its imports is deferred.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/future-releases/parts-with-imports/feature-specification.md#L244-L306)
void _testParts() => expectRules(
  '''
part of 'around.dart';
import 'dart:async' as Random;
import 'dart:async' as later;
import 'dart:async' as math;
Random? random; //! no type 'Random' here
final Random.Timer? timer = null;
final most = math.max(1, 2);
final least = later.min(1, 2); //! prefix has no such name
final Point<int>? point = null;
''',
  around: '''
import 'dart:math';
import 'dart:math' as math;
import 'dart:math' deferred as later;
part 'snippet.dart';
void main() {}
''',
);

void _testInstances() => expectRules('''
class Box<T> {
  int size = 1;
  int twice = size * 2; //! no name 'size' here
  late int more = size * 2;
  static int first() => size; //! no name 'size' here
  static T? value; //! type parameter is not available in a static context
  static Type type() => T; //! type parameter is not available in a static context
  Box();
  Box.of() : twice = size; //! no name 'size' here
  factory Box.made() => Box<T>().._set(size); //! no name 'size' here
  void _set(int value) {}
}
int outside() => size; //! no name 'size' here
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L15472-L15502)
void _testAbove() => expectRules('''
abstract class Shape {
  num get area;
  void draw() {}
}
class Circle extends Shape {
  num get area => super.area; //! 'area' is abstract in the superclass
  void draw() => super.draw();
  num get other => super.other; //! superclass has no member 'other'
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L4030-L4042)
void _testConstructors() => expectRules('''
class Named {
  Named.of();
}
class Below extends Named {} //! superclass has no constructor without arguments, so this class needs a constructor
class Many {
  int? some;
  int one = 1;
  Many(int this.some);
  Many.of(int? this.one); //! parameter type does not match the field
}
abstract class Shape {
  Shape();
  factory Shape.of() => throw '';
}
final made = Shape.of;
final tornOff = Shape.new; //! an abstract class cannot be instantiated
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.7/static-extension-methods/feature-specification.md#L78-L89)
void _testExtensions() => expectRules('''
extension Numbers on int {
  int get twice => this * 2;
  static int one() => 1;
  String toString() => ''; //! 'toString' is a member of every object
  int hash() => 1;
}
int twice() => Numbers(1).twice;
int text() => Numbers('').twice; //! expected int, found String
int wrong() => Numbers(1).one(); //! extension has no member 'one'
class Called {
  int Function() get call => () => 1;
}
int called() => Called()(); //! 'call' is not a method
final int Function() torn = Called(); //! expected int Function(), found Called
final Function held = Called().call;
extension on Box {
  void call() {}
}
class Box {}
void ofBox() => Box()();
final void Function() ofExtension = Box(); //! expected void Function(), found Box
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L21242-L21252)
void _testHidden() => expectRules('''
import 'dart:math' as math;
class Hides {
  int get String => 1;
  static void math() {}
  Object of(String value) => value; //! 'String' is not a type
  Object by(math.Point value) => value; //! 'math' is not a type
  void inside() {
    String text; //! 'String' is not a type
  }
}
class Below extends Hides {
  String text = '';
}
class Named {
  Named.String();
  String text = '';
  set Object(int value) {}
  Object? any;
}
''');

void _testFinal() => expectRules('''
void loop() {
  final int i;
  for (i in [1, 2]) {} //! a final variable can only be assigned once
}
void caught() {
  try {
  } catch (error) {
    error = ''; //! a final variable can only be assigned once
  }
}
void compared(_Own own) => own == ''; //! expected _Own?, found String
class _Own {
  bool operator ==(covariant _Own other) => true;
}
''');
