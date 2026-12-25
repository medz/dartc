import 'package:test/test.dart';

import 'support/snippets.dart';

void main() {
  group('exhaustiveness', _testExhaustiveness);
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
''';

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.0/patterns/exhaustiveness.md#L772-L1212)
void _testExhaustiveness() {
  test('of classes, enums and booleans', () {
    expectRules('''
$_sealed
int all(Shape shape) => switch (shape) { Circle() => 1, Square() => 2 };
int one(Shape shape) =>
    switch (shape) { Circle() => 1 }; //! No case matches some of the values.
int guarded(Shape shape) =>
    switch (shape) { //! No case matches some of the values.
      Circle() => 1,
      Square() when shape.hashCode > 1 => 2,
    };
int part(Shape shape) =>
    switch (shape) { //! No case matches some of the values.
      Circle(radius: 1) => 1,
      Square() => 2,
    };
int erased(Id id) => switch (id) { Circle() => 1, Square() => 2 };
void statement(Color color) {
  switch (color) { //! No case matches some of the values.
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
    switch (pair) { //! No case matches some of the values.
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
    switch (list) { //! No case matches some of the values.
      [] => 0,
      [_, _, ...] => 2,
    };
int nullable(Shape? shape) => switch (shape) {
  Circle? _? => 1,
  Square() => 2,
  Null _ => 3,
};
int present(Shape? shape) =>
    switch (shape) { //! No case matches some of the values.
      Circle() => 1,
      Square() => 2,
    };
int cast(Object? value) => switch (value) { _ as int => 1 };
int other(Object value) =>
    switch (value) { //! No case matches some of the values.
      1 as int => 1,
    };
''');
  });

  test('of a class with nothing below it', () {
    expectRules('sealed class None {} Never never(None n) => switch (n) {};');
  });
}

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/inference.md#L374-L386)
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
    final rest = down(n - 1); //! The type of what this returns depends on itself.
    return rest;
  }
  down(n);
}
''');
  });

  test('are not used before they are declared', () {
    expectRules('''
void variable() {
  print(later); //! This is used before it is declared.
  var later = 1;
}
void function() {
  int early() => later(); //! This is used before it is declared.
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

/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/2.7/static-extension-methods/feature-specification.md#L133-L190)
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
  On(text) * 2; //! The extension has no member '*'.
}
void value(String text) {
  print(On(text)); //! An extension that is applied is no value.
}
''');
  });
}
