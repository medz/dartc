import 'package:test/test.dart';

import 'support/snippets.dart';

void main() {
  test('a condition in a variable tells what it told', _testKept);

  test('identical tells of null what == does', _testIdentical);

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

void _testKept() => expectRules('''
class Box {
  final String? _text;
  Box(this._text);
}
int both(List<int> values) {
  final int first;
  final isFound = values.isNotEmpty && (first = values.first) > 0;
  if (isFound) return first;
  return first; //! may not be assigned yet
}
int either(List<int> values) {
  final int first;
  final isMissing = values.isEmpty || (first = values.first) > 0;
  if (!isMissing) return first;
  first = 0; //! a final variable can only be assigned once
  return 0;
}
int promoted(int? value) {
  final int? copy;
  final isFound = value != null && (copy = value) > 0;
  final isLarge = isFound && value > 9;
  if (isLarge) return value + (copy ?? 0);
  if (isFound) return copy; //! expected int, found int?
  return value; //! expected int, found int?
}
int unassigned(bool some) {
  final int value;
  final isSet = some ? (value = 1) > 0 || true : false;
  if (isSet) return value;
  value = 2;
  return value;
}
int reset(bool some) {
  int? value;
  var isSet = some && (value = 1) > 0;
  value = null;
  if (isSet) return value; //! expected int, found int?
  isSet = value != null;
  return 0;
}
int repeated(bool some) {
  int? value = 1;
  final isSet = value != null;
  while (some) {
    if (isSet) return value; //! expected int, found int?
    value = null;
  }
  return 0;
}
int captured(bool some) {
  int? value;
  final isSet = some && (value = 1) > 0;
  void clear() => value = null;
  clear();
  if (isSet) return value; //! expected int, found int?
  return 0;
}
int capturedAnswer(int? value) {
  var isSet = false;
  void set(bool other) => isSet = other;
  isSet = value != null;
  set(true);
  if (isSet) return value; //! expected int, found int?
  return 0;
}
int other(Box box) {
  final isSet = box._text != null;
  if (isSet) box._text.length;
  box = Box(null);
  if (isSet) return box._text.length; //! no member 'length' on String?
  return 0;
}
''');

void _testIdentical() => expectRules('''
import 'dart:core';
import 'dart:core' as core;
bool same(Object? a, Object? b) => a == b;
int second(String? text) => identical(text, null) ? 0 : text.length;
int first(String? text) => !identical(null, text) ? text.length : 0;
int nested(String? text) {
  if (core.identical((text), (null))) return 0;
  return text.length;
}
int kept(String? text) {
  final isMissing = identical(text, null);
  return isMissing ? 0 : text.length;
}
int never(String text) {
  if (identical(text, null)) {
  } else {
    return 1;
  }
}
int positive(String? text) =>
    identical(text, null) ? text.length : 0; //! no member 'length' on String?
int number(int? value) {
  if (identical(value, 1)) return value; //! expected int, found int?
  return 0;
}
int ofNull(String? text, Null nothing) {
  if (identical(text, nothing)) return 0;
  return text.length; //! no member 'length' on String?
}
int another(String? text) {
  if (same(text, null)) return 0;
  return text.length; //! no member 'length' on String?
}
int argument(Object? value) {
  if (identical(value is int, true)) return value; //! expected int, found Object?
  return 0;
}
void wrong(int? value) {
  identical(value, null, 1); //! too many positional arguments
  identical(null, b: value); //! no parameter with this name
}
''');
