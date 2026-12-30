import 'package:dartc_syntax/dartc_syntax.dart';
import 'package:test/test.dart';

import 'support/snippets.dart';

void main() {
  test('what came with a later version', _testLater);
  test('classes that say nothing of what others can do', _testClasses);
  test('constants behind case', _testCases);
  test('parameters', _testParameters);
  test('names that are only an underscore', _testUnderscores);
  test('private final fields', _testFields);
  test('what the arguments of a call tell', _testArguments);
  test('versions without null safety', _testNull);
  test('comments that are no version', _testComments);
}

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/class-modifiers/feature-specification.md#L917-L940)
void _testClasses() {
  const others = '''
class Plain {
  int get one => 1;
}
class Made {
  Made();
}
class Below extends Plain {}
''';
  expectRules('''
// @dart = 2.19
$others
class A with Plain {}
class B with Comparable<B> {
  int compareTo(B other) => 0;
}
class C extends Comparable<C> {
  int compareTo(C other) => 0;
}
class Named = Object with Plain;
class Twice = Object with Plain, Named;
class A2 with Named {}
class A3 with Twice {} //! class is not a mixin
class D with Made {} //! class is not a mixin
class E with Below {} //! class is not a mixin
class F implements int {} //! a final class cannot be a supertype in another library
''');
  expectRules('''
$others
class A with Plain {} //! class is not a mixin
class B extends Comparable<B> { //! an interface class cannot be extended in another library
  int compareTo(B other) => 0;
}
''');
}

/// The first of these was no pattern, and the last only a warning.
void _testCases() => expectRules('''
// @dart=2.12
enum Color { red, green }
const one = 1;
class Pair {
  final int a;
  const Pair(this.a);
}
String number(Object value) {
  switch (value) {
    case one + 1:
      return 'two';
    case -one:
      return 'less';
    case const Pair(1):
      return 'pair';
    case one | 4:
      return 'five';
    case value: //! not a constant expression
      return 'self';
  }
  return '';
}
int all(Color color) {
  switch (color) {
    case Color.red:
      return 1;
    case Color.green:
      return 2;
  }
}
int some(Color color) {
  switch (color) {
    case Color.red:
      return 1;
  }
  return 2;
}
''');

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.13/primary-constructors/feature-specification.md#L1027-L1037)
void _testParameters() {
  expectRules('''
// @dart = 2.12
class A {
  int b;
  A(this.b, var c, final int d, {int e: 4}) {
    c = d;
    d = 1; //! cannot assign to this
  }
  factory() {
    return 1;
  }
}
''');
  expectRules('''
// @dart = 3.12
void f(final int a) {
  a++; //! cannot assign to this
}
void g([final a = 1, var b]) => b = a;
''');
}

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.7/wildcard-variables/feature-specification.md#L79-L138)
void _testUnderscores() {
  expectRules(r'''
// @dart = 3.6
int f(int _) => _ + 1;
String g(int _) => '$_';
int h(int _, int _) => 1; //! name is already declared
int i() {
  var _ = 1;
  return _;
}
int j((int, int) pair) {
  var (_, _) = pair;
  final (a, _) = pair;
  return switch (pair) {
    (_, 1) => a,
    _ => _, //! no name '_' here
  };
}
''');
  expectRules('''
int f(int _) => _ + 1; //! no name '_' here
int h(int _, int _) => 1;
''');
}

void _testFields() {
  const code = '''
class A {
  final int? _a;
  A(this._a);
  int get b => _a == null ? 0 : _a;''';
  const rest = '\n}\n';
  expectRules('$code$rest');
  expectRules(
    '// @dart = 3.1\n$code //! '
    "expected int, found int?$rest",
  );
}

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.18/horizontal-inference/feature-specification.md#L200-L316)
void _testArguments() {
  const code = '''
int sum(List<int> all) => all.fold(0, (a, b) => a + b);
String text(List<int> all) => all.fold('', (a, b) => a + '\$b');
var longest = ['a'].fold(0, (a, b) => a.isEven ? a : b.length);''';
  expectRules('// @dart = 2.18\n$code\n');
  expectRules("// @dart = 2.17\n$code //! no member 'isEven' on Object?\n");
}

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.8/language-versioning/feature-specification.md#L211)
void _testLater() {
  const later = {
    'class C<T> { const C(); }\n@C<int>() var a = 1;': (2, 14),
    'List<T Function<T>(T)>? a;': (2, 14),
    'T f<T>(T a) => a;\nvar a = [f];': (2, 14),
    'typedef F = T Function<T>(T);\nclass A<T extends F> {}': (2, 14),
    'class C {}\nvar a = C.new;': (2, 15),
    'T f<T>(T a) => a;\nvar g = f<int>;': (2, 15),
    'class A { A(int a); }\nclass B extends A { B(super.a); }': (2, 17),
    'void f(int a, {int b = 1}) {}\nvoid g() => f(b: 1, 2);': (2, 17),
    'enum E { a; int get b => 1; }': (2, 17),
    'enum E { a(1); const E(int a); }': (2, 17),
    'library;': (2, 19),
    'var a = (1, 2);': (3, 0),
    '(int, int)? a;': (3, 0),
    'var a = switch (1) { _ => 2 };': (3, 0),
    'void f() { if (1 case 1) {} }': (3, 0),
    'void f() { final [a] = [1]; }': (3, 0),
    'sealed class A {}': (3, 0),
    'extension type A(int a) {}': (3, 3),
    'var a = [?null];': (3, 8),
    'int a = .parse("1");': (3, 10),
    'class A { int? _a; A({this._a}); }': (3, 12),
    'class A(int a);': (3, 13),
    'class A;': (3, 13),
    'class A { new(); }': (3, 13),
    'class A { A(); factory b() => throw 1; }': (3, 13),
    'enum E { a; E(); }': (3, 13),
    'extension type A(final int a) {}': (3, 13),
  };
  for (final MapEntry(key: code, value: (major, minor)) in later.entries) {
    expect(_isAllowed(code, major, minor), isTrue, reason: 'new: $code');
    final (a, b) = minor > 0 ? (major, minor - 1) : (major - 1, 19);
    expect(_isAllowed(code, a, b), isFalse, reason: code);
  }
}

bool _isAllowed(String code, int major, int minor) {
  try {
    expectRules('// @dart = $major.$minor\n$code');
    return true;
  } on Object {
    return false;
  }
}

void _testNull() => expect(
  () => expectRules('// @dart = 2.11\nint a = null;'),
  throwsA(
    isA<Object>().having(
      (failure) => '$failure',
      'text',
      contains('language versions without null safety are not supported'),
    ),
  ),
);

/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.8/language-versioning/feature-specification.md#L91-L133)
void _testComments() {
  final found = {
    for (final text in [
      '// @dart = 2.19',
      '//@dart=3.6  ',
      '/* first */\n// more\n// @dart = 2.12\n// and more',
      '/// @dart = 2.19',
      '// @dart = 2.19 or so',
      '// in @dart = 2.19',
      '/* @dart = 2.19 */',
      '// @dart = 2',
      'library a;\n// @dart = 2.19',
    ])
      text: _versionOf(text),
  };
  expect(found.values, [
    LanguageVersion(2, 19),
    LanguageVersion(3, 6),
    LanguageVersion(2, 12),
    for (var i = 0; i < 6; i++) LanguageVersion.latest,
  ]);
}

LanguageVersion _versionOf(String text) {
  final tree = Tree();
  Parser(Names()).parse(tree, .fromList('$text\n'.codeUnits));
  return tree.version;
}
