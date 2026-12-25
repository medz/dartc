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

void main() {
  test('tells what starts alike apart', () {
    const statements = {
      'a ? b(c) : d;': '⟨s ⟨e a ? b ( c ) : d ⟩ ⟩',
      'a ? b = c : d;': '⟨s ⟨e a ? ⟨e b = c ⟩ : d ⟩ ⟩',
      'a? b = c;': '⟨v ⟨t a ? ⟩ b = c ⟩',
      'a?[b];': '⟨s a ? [ b ] ⟩',
      'a ? [b] : c;': '⟨s ⟨e a ? [ b ] : c ⟩ ⟩',
      'a ? b?[c] : d;': '⟨s ⟨e a ? b ? [ c ] : d ⟩ ⟩',
      'a is b ? c : d;': '⟨s ⟨e ⟨e a is ⟨t b ⟩ ⟩ ? c : d ⟩ ⟩',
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
    const failures = {
      'var a = ;': 8,
      'var a = b == c == d;': 15,
      'var a = b[c]() = d;': 15,
      'f() { a = 1 }': 12,
      'f() sync* => a;': 10,
      'var a = "b;': 8,
      'var a = [b);': 10,
      'var a = 0x;': 10,
      'class A { static static a; }': 17,
      '/* a': 0,
    };
    failures.forEach((source, offset) {
      expect(
        () => tokensOf(utf8.encode(source)),
        throwsA(isA<SyntaxFailure>().having((f) => f.offset, 'offset', offset)),
        reason: source,
      );
    });
  });
}
