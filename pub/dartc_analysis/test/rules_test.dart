import 'package:test/test.dart';

import 'support/snippets.dart';

void main() {
  group('exhaustiveness', _testExhaustiveness);
  group('exhaustiveness', _testNull);
  group('functions', _testFunctions);
  group('extensions', _testExtensions);
}

const _sealed = '''
sealed class Shape {}
class Circle extends Shape { double radius = 1; }
class Square extends Shape {}
enum Color { red, green }
enum Of<T> { number<int>(), text<String>(), fraction<double>() }
extension type Id(Shape shape) {}
sealed class Above<T> {}
class OfId extends Above<Id> {}
class OfShape extends Above<Shape> {}
class OfText extends Above<String> {}
''';

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/patterns/exhaustiveness.md#L772-L1212)
void _testExhaustiveness() {
  test('of classes, enums and booleans', () {
    expectRules('''
$_sealed
int all(Shape shape) => switch (shape) { Circle() => 1, Square() => 2 };
int one(Shape shape) =>
    switch (shape) { Circle() => 1 }; //! cases do not cover all values
int guarded(Shape shape) =>
    switch (shape) { //! cases do not cover all values
      Circle() => 1,
      Square() when shape.hashCode > 1 => 2,
    };
int part(Shape shape) =>
    switch (shape) { //! cases do not cover all values
      Circle(radius: 1) => 1,
      Square() => 2,
    };
int erased(Id id) => switch (id) { Circle() => 1, Square() => 2 };
int above(Above<Id> of) => switch (of) { OfId() => 1, OfShape() => 2 };
int aboveAll(Above<Id> of) =>
    switch (of) { OfShape() => 2 }; //! cases do not cover all values
sealed class Base<T> {}
class Bounded<T extends Id> extends Base<Id> {}
int bounded(Base<Id> of) => switch (of) { Bounded<Id>() => 1 };
int boundedByAll(Base<Id> of) => switch (of) { Bounded() => 1 };
void statement(Color color) {
  switch (color) { //! cases do not cover all values
    case .red:
  }
}
int numbers(Of<num> of) => switch (of) { .number => 1, .fraction => 2 };
int pairs((bool, Color) pair) => switch (pair) {
  (true, _) => 1,
  (false, .red) => 2,
  (_, .green) => 3,
};
int pair((bool, Color) pair) =>
    switch (pair) { //! cases do not cover all values
      (true, _) => 1,
      (false, .red) => 2,
    };
''');
  });

  test('of lists and what can be null', () {
    expectRules('''
$_sealed
int lengths(List<int> list) => switch (list) {
  [] => 0,
  [_] => 1,
  [_, ..., _] => 2,
};
int length(List<int> list) =>
    switch (list) { //! cases do not cover all values
      [] => 0,
      [_, _, ...] => 2,
    };
int nullable(Shape? shape) => switch (shape) {
  Circle? _? => 1,
  Square() => 2,
  Null _ => 3,
};
int present(Shape? shape) =>
    switch (shape) { //! cases do not cover all values
      Circle() => 1,
      Square() => 2,
    };
int cast(Object? value) => switch (value) { _ as int => 1 };
int other(Object value) =>
    switch (value) { //! cases do not cover all values
      1 as int => 1,
    };
''');
  });

  test('of a class with nothing below it', () {
    expectRules('sealed class None {} Never never(None n) => switch (n) {};');
  });
}

void _testNull() {
  test('of types that have null without a question mark', () {
    expectRules('''
import 'dart:async';
extension type Any(dynamic value) {}
int any(dynamic value) => switch (value) { null => 0, Object _ => 1 };
int check(dynamic value) => switch (value) { final v? => 1, null => 0 };
int more(dynamic value) =>
    switch (value) { int _ => 2, null => 0, Object _ => 1 };
int first(List<dynamic> list) => switch (list) {
  [] => 0,
  [null, ...] => 1,
  [Object _, ...] => 2,
};
int field((dynamic,) value) => switch (value) { (null,) => 0, (_?,) => 1 };
int bound<T extends dynamic>(T value) =>
    switch (value) { null => 0, Object _ => 1 };
int free<T>(T value) => switch (value) { null => 0, Object _ => 1 };
int later(FutureOr<dynamic> value) =>
    switch (value) { null => 0, Object _ => 1 };
int number(FutureOr<int?> value) => switch (value) {
  FutureOr<int?> _? => 1,
  null => 0,
};
int check1<T>(T value) => switch (value) { T _? => 1, null => 0 };
int check2<T extends dynamic>(T value) =>
    switch (value) { T _? => 1, null => 0 };
int check3<T extends FutureOr<int?>>(T value) =>
    switch (value) { T _? => 1, null => 0 };
int check4<T extends num?>((T, bool) value) => switch (value) {
  (T _?, _) => 1,
  (null, true) => 2,
  (null, false) => 3,
};
int check5<T>(T? value) => switch (value) { T _? => 1, null => 0 };
int inside(Any value) => switch (value) { null => 0, Object _ => 1 };
int noNull(dynamic value) =>
    switch (value) { Object _ => 1 }; //! cases do not cover all values
int noObject(dynamic value) =>
    switch (value) { null => 0, int _ => 1 }; //! cases do not cover all values
''');
  });

  test('of a null check on a type that has null', () {
    expectRules('''
import 'dart:async';
int any(dynamic value) =>
    switch (value) { dynamic _? => 1 }; //! cases do not cover all values
int nullable(Object? value) =>
    switch (value) { dynamic _? => 1 }; //! cases do not cover all values
int later(FutureOr<int?> value) =>
    switch (value) { FutureOr<int?> _? => 1 }; //! cases do not cover all values
int free<T>(T value) =>
    switch (value) { T _? => 1 }; //! cases do not cover all values
int bound<T extends FutureOr<int?>>(T value) =>
    switch (value) { T _? => 1 }; //! cases do not cover all values
int other<T, S>(T value) =>
    switch (value) { S _? => 1, null => 0 }; //! cases do not cover all values
''');
  });
}

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/inference.md#L374-L386)
void _testFunctions() {
  test('without a type can only call themselves where none is asked for', () {
    expectRules('''
void unused(int n) {
  down(int n) {
    if (n > 0) down(n - 1);
    return n;
  }
  down(n);
}
void wanted(int n) {
  down(int n) {
    if (n == 0) return 0;
    final int rest = down(n - 1);
    return rest;
  }
  down(n);
}
void used(int n) {
  down(int n) {
    if (n == 0) return 0;
    final rest = down(n - 1); //! return type depends on itself
    return rest;
  }
  down(n);
}
''');
  });

  test('are not used before they are declared', () {
    expectRules('''
void variable() {
  print(later); //! used before its declaration
  var later = 1;
}
void function() {
  int early() => later(); //! used before its declaration
  int later() => 1;
}
void wildcards<_, _>() {
  void _() {}
  int _(int _) => 1;
  var _ = 1, _ = 2;
}
''');
  });
}

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.7/static-extension-methods/feature-specification.md#L133-L190)
void _testExtensions() {
  test('are applied by their names', () {
    expectRules('''
extension On on String {
  int operator [](int index) => index;
  void operator []=(int index, int value) {}
  int operator -() => 1;
  int operator +(int other) => other;
  int call(int value) => value;
}
void allowed(String text, String? other) {
  int sum = -On(text) + (On(text) + 1) + On(text)[0] + On(text)(1);
  On(text)[1] += sum;
  int? maybe = On(other)?[0];
  final before = On(text)[0]++;
}
void missing(String text) {
  On(text) * 2; //! extension has no member '*'
}
void value(String text) {
  print(On(text)); //! an applied extension is not a value
}
''');
  });
}
