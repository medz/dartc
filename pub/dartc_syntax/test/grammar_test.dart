import 'dart:convert';

import 'package:dartc_syntax/dartc_syntax.dart';
import 'package:test/test.dart';

import 'support/tokens.dart';

/// The tokens of a statement in the body of an `async` function.
String _statement(String text) {
  final tokens = tokensOf(utf8.encode('f() async { $text }'));
  return tokens.sublist(7, tokens.length - 3).join(' ');
}

String _member(String text) {
  final tokens = tokensOf(utf8.encode('class C { $text }'));
  return tokens.sublist(3, tokens.length - 1).join(' ');
}

/// Sources that the grammar does not allow, with the place where that shows.
const _failures = {
  'var a = ;': 8,
  '@required() f() {}': 1,
  '@required.a f() {}': 1,
  'var a = b == c == d;': 15,
  'var a = b[c]() = d;': 15,
  'f() { a = 1 }': 12,
  'f() sync* => a;': 10,
  'var a = "b;': 8,
  'var a = [b);': 10,
  'var a = (b, [c);': 12,
  'f() { a = 1; ] }': 13,
  'class A(int a) { this => 1; }': 22,
  'class A(int a) { this async {} }': 22,
  'f() { a = 1\n }': 10,
  'f() { a =\n }': 11,
  'var a = 0x;': 10,
  'class A { static static a; }': 17,
  '/* a': 0,
  "var a = '\\x4';": 9,
  "var a = '\\u{110000}';": 9,
  "var a = '\\u{}';": 9,
  'var a = (b: 1, b: 2);': 15,
  'var a = (1, hashCode: 2);': 12,
  '(int, {int \$1}) a = b;': 11,
  '(int, {int _b}) a = b;': 11,
  'var a = b is c is d;': 15,
  'var a = b as c<(@d<> e,)>;': 16,
  'var a = b as c<Function<@d<> e>()>;': 23,
  'class A { b() => super; }': 17,
  'class A { b() => 1 + super; }': 21,
  'f() { switch (a) { default: case 1: } }': 28,
  'f() { switch (a) { default: b; case 1: } }': 31,
  "import 'a'; library b;": 12,
  "part 'a'; import 'b';": 10,
  "export 'a' as b;": 11,
  'import a /b;': 9,
  'import a/ b;': 8,
  'import a/**/.b;': 12,
  'import a/1;': 9,
  'part a/b;': 0,
  'class A(int a) = B with C;': 15,
  'extension type on C {}': 10,
  'enum A {}': 8,
  'enum A(int a);': 13,
  'enum A { a<int>, b }': 15,
  'class A { abstract A(); }': 19,
  'class A { static A.b(); }': 10,
  'f() { var (a, var b) = c; }': 18,
  'f() { for (final [final a] in b) {} }': 24,
  'f() { for (;;,) {} }': 13,
  'f() { for (;; a,,) {} }': 16,
  'f() { switch (a) { case {}: } }': 25,
  'var a = const (1);': 8,
  'f() { late a = 1; }': 6,
};

/// The words that are keywords in some places and names in all others.
/// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L17501-L17527)
const _names = [
  ...['abstract', 'as', 'async', 'augment', 'await', 'base', 'covariant'],
  ...['deferred', 'dynamic', 'export', 'extension', 'external', 'factory'],
  ...['Function', 'get', 'hide', 'implements', 'import', 'interface', 'late'],
  ...['library', 'mixin', 'of', 'on', 'operator', 'part', 'required'],
  ...['sealed', 'set', 'show', 'static', 'sync', 'typedef', 'when', 'yield'],
];

/// The tokens of [source] without the places of its literals.
List<String> _withoutPlaces(String source) => [
  for (final token in tokensOf(utf8.encode(source)))
    if (!RegExp(r'^@\d').hasMatch(token)) token,
];

void _takesNames() {
  const sources = [
    'class A { A({@W this.x, @W int W = 1, @p.W required int b}); }',
    'class A { @W @W final int W = W; @W static int x = 1; }',
    '@W void f(@W (int, int) a, [@W void Function()? W]) {}',
    'f({required W, int W = 1}) => W;',
    'f({required int W}) => g(W: W);',
    'class A { A({this.W, required this.W}); int W(int a) => W(a); }',
    'T W<T>(T a) => a; get W => 1; set W(a) {}',
    'f() { @W var W = 1; W = W + 1; W++; W.a; W[0]; }',
    'f() { @W final int a = W; int W(@W a) => a; W(1); }',
    'f() { W: for (final W in W) { break W; } }',
  ];
  for (final source in sources) {
    final tokens = _withoutPlaces(source);
    for (final word in _names) {
      final text = source.replaceAll(RegExp(r'\bW\b'), word);
      final expected = [for (final t in tokens) t == 'W' ? word : t];
      expect(_withoutPlaces(text), expected, reason: text);
    }
  }
}

void main() {
  test('takes a comma after the last update of a loop', () {
    for (final updates in ['a', 'a, b']) {
      expect(
        _statement('for (;; $updates,) {}'),
        _statement('for (;; $updates) {}'),
      );
    }
  });

  test('takes a word as a name where it is no keyword', _takesNames);

  test('tells what starts alike apart', () {
    const statements = {
      'a ? b(c) : d;': '⟨s ⟨e a ? b ( c ) : d ⟩ ⟩',
      'a ? b = c : d;': '⟨s ⟨e a ? ⟨e b = c ⟩ : d ⟩ ⟩',
      'a? b = c;': '⟨v ⟨t a ? ⟩ b = c ⟩',
      'a?[b];': '⟨s a ? [ b ] ⟩',
      'a ? [b] : c;': '⟨s ⟨e a ? [ b ] : c ⟩ ⟩',
      'a ? b?[c] : d;': '⟨s ⟨e a ? b ? [ c ] : d ⟩ ⟩',
      'a is b ? c : d;': '⟨s ⟨e ⟨e a is ⟨t b ⟩ ⟩ ? c : d ⟩ ⟩',
      'a as b < c && d > e;':
          '⟨s ⟨e ⟨e ⟨e a as ⟨t b ⟩ ⟩ < c ⟩ && ⟨e d > e ⟩ ⟩ ⟩',
      'a as b<c> == d;': '⟨s ⟨e ⟨e a as ⟨t b < ⟨t c ⟩ > ⟩ ⟩ == d ⟩ ⟩',
      'a as b? ?? c;': '⟨s ⟨e ⟨e a as ⟨t b ? ⟩ ⟩ ?? c ⟩ ⟩',
      'f(a<b, c>(d));': '⟨s f ( a < ⟨t b ⟩ ⟨t c ⟩ > ( d ) ) ⟩',
      'f(a < b, c > d);': '⟨s f ( ⟨e a < b ⟩ ⟨e c > d ⟩ ) ⟩',
      'a < b > c;': '⟨v ⟨t a < ⟨t b ⟩ > ⟩ c ⟩',
      'a >>> b >= c;': '⟨s ⟨e ⟨e a >>> b ⟩ >= c ⟩ ⟩',
      'a >>>= b;': '⟨s ⟨e a >>>= b ⟩ ⟩',
      '(a, b) c = d;': '⟨v ⟨t ( ⟨f ⟨t a ⟩ ⟩ ⟨f ⟨t b ⟩ ⟩ ) ⟩ c = d ⟩',
      '(a, b) = c;': '⟨s ⟨e ⟨p ( ⟨p a ⟩ ⟨p b ⟩ ) ⟩ = c ⟩ ⟩',
      'a(b) => c;': '⟨d a ( ⟨f b ⟩ ) => c ⟩',
      '<a>(b) => c;': '⟨s ⟨d < ⟨f a ⟩ > ( ⟨f b ⟩ ) => c ⟩ ⟩',
      'await a;': '⟨s ⟨e await a ⟩ ⟩',
      'a..b = c..d();': '⟨s ⟨e a ⟨e .. b = c ⟩ .. d ( ) ⟩ ⟩',
    };
    statements.forEach((source, tokens) {
      expect(_statement(source), tokens, reason: source);
    });
  });

  test('takes the type of a function before a field and what super takes', () {
    const members = {
      'C(void Function() this.a);':
          '⟨d new ( ⟨f ⟨t ⟨t void ⟩ Function ( ) ⟩ this . a ⟩ ) ⟩',
      'C(a Function(b)? super.c);':
          '⟨d new ( ⟨f ⟨t ⟨t a ⟩ Function ( ⟨f ⟨t b ⟩ ⟩ ) ? ⟩ super . c ⟩ ) ⟩',
      'C({required Function<a>(a) this.b});': '⟨d new ( { ⟨f required ⟨t Function < ⟨f a ⟩ > ( ⟨f ⟨t a ⟩ ⟩ ) ⟩ this . b ⟩ } ) ⟩',
      'C(void Function());': '⟨d new ( ⟨f ⟨t void ⟩ Function ( ) ⟩ ) ⟩',
      'C(void this.a());': '⟨d new ( ⟨f ⟨t void ⟩ this . a ( ) ⟩ ) ⟩',
    };
    members.forEach((source, tokens) {
      expect(_member(source), tokens, reason: source);
    });
  });

  test('lets the grammar decide where a function can be', () {
    expect(
      _member('C() : a = (b) { c; }'),
      '⟨d new ( ) : a = ( b ) ⟨s { ⟨s c ⟩ } ⟩ ⟩',
    );
    expect(
      _statement('a = switch (b) { _ when (c) => d };'),
      '⟨s ⟨e a = ⟨e switch ( b ) { ⟨p _ ⟩ when ( c ) => d } ⟩ ⟩ ⟩',
    );
  });

  test('stops at the first place that the grammar does not allow', () {
    _failures.forEach((source, offset) {
      expect(
        () => tokensOf(utf8.encode(source)),
        throwsA(isA<SyntaxFailure>().having((f) => f.offset, 'offset', offset)),
        reason: source,
      );
    });
  });
}
