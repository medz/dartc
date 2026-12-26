import 'package:test/test.dart';

import 'support/snippets.dart';

void main() {
  test('each statement tells what is wrong in it', () {
    expectRules('''
int half(int value) => value ~/ 2;
int first() {
  half('a'); //! expected int, found String
  if (half(1) > 0) {
    half(true); //! expected int, found bool
  }
  void inner() {
    half(null); //! expected int, found Null
  }
  inner();
  return ''; //! expected int, found String
}
''');
  });

  test('nothing is wrong because of another statement', () {
    expectRules('''
int half(int value) => value ~/ 2;
int declares() {
  int a = ''; //! expected int, found String
  final b = half(''); //! expected int, found String
  final (c, d) = half(''); //! expected int, found String
  void e() => half(''); //! expected int, found String
  int f(String text) => text; //! expected int, found String
  e();
  return a + b + c.length + d + f('').isEven;
}
int assigns(int? value) {
  final int a;
  a = half(''); //! expected int, found String
  if (value == null) {
    return half(''); //! expected int, found String
  }
  half(a, value); //! too many positional arguments
  return a + value;
}
int reads() {
  final int a;
  late final int b;
  half(a); //! not assigned yet
  half(b); //! not assigned yet
  a = 1;
  b = 2;
  a = 3; //! a final variable can only be assigned once
  return a + b;
}
int throws(int? value) {
  if (value == null) throw half(''); //! expected int, found String
  return value;
}
int returns(bool some) {
  if (some) return half(''); //! expected int, found String
  while (half('')) { //! expected int, found String
    return 1;
  }
}
void inner(bool some) {
  int declared() {
    if (half('')) return 1; //! expected int, found String
  }
  int ends() {} //! missing return of int
  final closure = () {
    if (half('')) return 1; //! expected int, found String
  };
  declared() + ends() + closure();
}
''');
  });
  test('what an assertion changes', _testAssertions);
  test('selectors after a test for null', _testSelectors);
}

/// A program without assertions does nothing of what is in them.
void _testAssertions() => expectRules('''
int later(int value) {
  late int result;
  assert(() {
    result = value;
    return true;
  }());
  return result;
}
int never(int value) {
  int result;
  assert((result = value) > 0);
  return result; //! may not be assigned yet
}
int cleared() {
  int? value = 1;
  assert((value = null) == null);
  return value; //! expected int, found int?
}
int tested(int? value) {
  assert(value != null, 'no value');
  return value; //! expected int, found int?
}
''');

/// `?.` skips nothing where its target has no null. The type of that is
/// believed as anywhere else.
void _testSelectors() => expectRules('''
class Box {
  void put(int value) {}
  Never fail() => throw '';
}
int put(Box? box) {
  int value;
  if (box != null) {
    box?.put(value = 1);
  } else {
    value = 2;
  }
  return value;
}
int cascade(Box? box) {
  int value;
  if (box != null) {
    box?..put(1)..put(value = 1);
  } else {
    value = 2;
  }
  return value;
}
int skipped(Box? box) {
  int value;
  box?.put(value = 1);
  return value; //! may not be assigned yet
}
int left(Box box) {
  box?.fail();
}
int stays(Box? box) { //! missing return of int
  box?.fail();
}
''');
