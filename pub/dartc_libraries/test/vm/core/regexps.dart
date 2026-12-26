import 'package:dartc_libraries/core/core.dart' as ours;
import 'package:test/test.dart';

typedef RegExp = ours.RegExp;

RegExp _pattern(String source, String flags) => RegExp(
  source,
  caseSensitive: !flags.contains('i'),
  multiLine: flags.contains('m'),
  dotAll: flags.contains('s'),
  unicode: flags.contains('u'),
);

/// Checks the text of the first match and of its groups, or that there is none.
void _check(String source, String flags, String input, List<String?>? groups) {
  final match = _pattern(source, flags).firstMatch(input);
  final found = match == null
      ? null
      : [for (var i = 0; i <= match.groupCount; i++) match[i]];
  expect(found, groups, reason: '/$source/$flags in "$input"');
}

/// The order of the choices, with the examples of the notes in ECMA-262.
void _checkChoices() {
  _check('a|ab', '', 'abc', ['a']);
  _check('((a)|(ab))((c)|(bc))', '', 'abc', [
    ...['abc', 'a', 'a', null, 'bc', null, 'bc'],
  ]);
  _check('a[a-z]{2,4}', '', 'abcdefghi', ['abcde']);
  _check('a[a-z]{2,4}?', '', 'abcdefghi', ['abc']);
  _check('(aa|aabaac|ba|b|c)*', '', 'aabaac', ['aaba', 'ba']);
  _check('(z)((a+)?(b+)?(c))*', '', 'zaacbbbcac', [
    ...['zaacbbbcac', 'z', 'ac', 'a', null, 'c'],
  ]);
  _check('(a*)*', '', 'b', ['', null]);
  _check(r'(a*)b\1+', '', 'baaaac', ['b', '']);
  _check('(?=(a+))', '', 'baaabac', ['', 'aaa']);
  _check(r'(?=(a+))a*b\1', '', 'baaabac', ['aba', 'a']);
  _check(r'(.*?)a(?!(a+)b\2c)\2(.*)', '', 'baaabaac', [
    ...['baaabaac', 'ba', null, 'abaac'],
  ]);
}

void _checkRepeats() {
  _check('x*y', '', 'aaxxxy', ['xxxy']);
  _check('".*"', '', 'say "a" and "b".', ['"a" and "b"']);
  _check('".*?"', '', 'say "a" and "b".', ['"a"']);
  _check(r'(\d+)-(\d+)', '', 'on 12-345', ['12-345', '12', '345']);
  _check(r'(\w+)\d', '', 'abc123', ['abc123', 'abc12']);
  _check('^(?:ab){2,3}', '', 'abababab', ['ababab']);
  _check('^(?:ab){2,3}?', '', 'abababab', ['abab']);
  _check('^(?:ab){2,}c', '', 'abc', null);
  _check('(?:a|b)+?c', '', 'xabac', ['abac']);
  _check('(?:a|(b))+', '', 'ab', ['ab', 'b']);
  _check('(?:a|(b))+', '', 'ba', ['ba', null]);
  _check('(?:a?){3}b', '', 'aab', ['aab']);
  _check('(|b){2}a', '', 'ba', ['ba', 'b']);
  _check('(?:a?)*?b', '', 'aab', ['aab']);
  _check('a{0}b', '', 'ab', ['b']);
  _check('(a){0}b', '', 'ab', ['b', null]);
  _check('a{,2}', '', 'aa a{,2}', ['a{,2}']);
  _check('((a{1,2}){1,2}){1,2}b', '', 'aaaaaab', ['aaaaaab', 'aa', 'aa']);
  _check(r'(?:\w+\s?)+!', '', 'one two three!', ['one two three!']);
}

void _checkConditions() {
  _check('^b', '', 'a\nb', null);
  _check('^b', 'm', 'a\nb', ['b']);
  _check(r'a$', '', 'a\nb', null);
  _check(r'a$', 'm', 'a\u2028b', ['a']);
  _check(r'\bcat\b', '', 'concat cat', ['cat']);
  _check(r'\Bcat', '', 'cat concat', ['cat']);
  _check('a(?=b)', '', 'acab', ['a']);
  _check('a(?!c)', '', 'acab', ['a']);
  _check(r'(?<=\$)\d+', '', r'5 $42', ['42']);
  _check(r'(?<!\$)\b\d+', '', r'$42 7', ['7']);
  // Within a condition on what is before, terms match from the end.
  _check(r'(?<=(\d+)(\d+))$', '', '1053', ['', '1', '053']);
  _check(r'(?<=\1(.))x', '', 'abbx', ['x', 'b']);
  _check('(?<=^|a)b', '', 'cab', ['b']);
  _check('(?<=a{2})b', '', 'abaab', ['b']);
  _check('(?:(?=(a))a)+b', '', 'aab', ['aab', 'a']);
  _check('(?=(a|ab))abc|(?:)', '', 'abc', ['abc', 'a']);
  _check('(?:(?=(a)))?c', '', 'c', ['c', null]);
}

void _checkCharacters() {
  _check('.', '', '\n\u2029x', ['x']);
  _check('.', 's', '\n', ['\n']);
  _check(r'\cJ\x41\u0042\t\0', '', '\nAB\t\x00', ['\nAB\t\x00']);
  _check(r'[\b]', '', '\b', ['\b']);
  _check(r'\s+', '', 'a \u00a0\ufeff\u3000b', [' \u00a0\ufeff\u3000']);
  _check(r'[^\d\s]+', '', '1 é\u4e00 2', ['é\u4e00']);
  _check('[]', '', 'a', null);
  _check('[^]', '', '\n', ['\n']);
  _check('[a-c-e]+', '', 'd-ace', ['-ace']);
  _check('[]a]', '', ']a]', null);
  _check(r'\u4e00+', '', 'a\u4e00\u4e00', ['\u4e00\u4e00']);
}

void _checkCase() {
  _check('straSSe', 'i', 'STRAssE', ['STRAssE']);
  _check('[a-c]+', 'i', 'xABCd', ['ABC']);
  _check('[^a]', 'i', 'Ab', ['b']);
  _check(r'(ab)\1', 'i', 'xABab', ['ABab', 'AB']);
  _check('σ+', 'i', 'Σσς', ['Σσς']);
  // Only patterns by characters have what is not ASCII for a letter that is.
  _check('[k-s]', 'i', '\u212a\u017f', null);
  _check('[k-s]+', 'iu', '\u212a\u017f', ['\u212a\u017f']);
  _check(r'\w+', 'i', '\u212a', null);
  _check(r'\w+', 'iu', '\u212a', ['\u212a']);
  _check('ß', 'i', '\u1e9e', null);
  _check('ß', 'iu', '\u1e9e', ['\u1e9e']);
  _check('ı', 'iu', 'I', null);
  _check('\u{10400}', 'iu', '\u{10428}', ['\u{10428}']);
  _check('(\u{10400})\\1', 'iu', '\u{10428}\u{10400}', [
    ...['\u{10428}\u{10400}', '\u{10428}'],
  ]);
}

void _checkUnicode() {
  _check('^.\$', '', '\u{1f600}', null);
  _check('^.\$', 'u', '\u{1f600}', ['\u{1f600}']);
  _check(r'\ud83d', '', '\u{1f600}', ['\ud83d']);
  _check(r'\ud83d', 'u', '\u{1f600}', null);
  _check(r'\ude00', 'u', '\u{1f600}\ude00', ['\ude00']);
  _check(r'\ud83d\ude00', 'u', '\u{1f600}', ['\u{1f600}']);
  _check(r'\u{1F600}{2}', 'u', '\u{1f600}\u{1f600}', ['\u{1f600}\u{1f600}']);
  _check('[\u{1f600}-\u{1f602}]+x', 'u', '\u{1f601}\u{1f602}x', [
    '\u{1f601}\u{1f602}x',
  ]);
  _check('(?<=\u{1f600})x', 'u', '\u{1f600}x', ['x']);
  _check('.*\u{1f600}', 'u', 'a\u{1f600}\u{1f600}b', ['a\u{1f600}\u{1f600}']);
  _check(r'\p{Lu}+', 'u', 'abÀÉc', ['ÀÉ']);
  _check(r'\p{L}+', 'u', '1aÉ\u4e00', ['aÉ\u4e00']);
  _check(r'\P{Letter}+', 'u', 'ab12c', ['12']);
  _check(r'[\p{Script=Greek}\d]+', 'u', 'aαβ1', ['αβ1']);
  _check(r'\p{sc=Han}', 'u', 'a\u4e00', ['\u4e00']);
  _check(r'\p{scx=Deva}', 'u', '\u0964', ['\u0964']);
  _check(r'\p{sc=Deva}', 'u', '\u0964', null);
  _check(r'\p{Any}', 'u', '\u{10ffff}', ['\u{10ffff}']);
  _check(r'\p{ASCII}', 'u', 'é', null);
  _check(r'\p{gc=Nd}+', 'u', 'a\u0661\u0662', ['\u0661\u0662']);
  _check(r'\p{Emoji_Presentation}', 'u', '1\u{1f600}', ['\u{1f600}']);
}

/// Annex B.1.2 of ECMA-262, which only patterns without Unicode follow.
void _checkOldSyntax() {
  _check(r'\1(a)', '', 'aa', ['a', 'a']);
  _check(r'(a)\2', '', 'a\x02', ['a\x02', 'a']);
  _check(r'\101\8', '', 'A8', ['A8']);
  _check(r'\c', '', r'\c', [r'\c']);
  _check(r'[\c1]', '', '\x11', ['\x11']);
  _check(r'\u12\x1', '', 'u12x1', ['u12x1']);
  _check(r'x{1', '', 'x{1', ['x{1']);
  _check(']}', '', ']}', [']}']);
  _check(r'[\w-z]+', '', '-a', ['-a']);
  _check('(?=a)*b', '', 'b', ['b']);
  _check('(?:(?<=a))*b', 'u', 'b', ['b']);
  _check(r'\k<a>', '', 'k<a>', ['k<a>']);
  _check(r'\p{L}', '', 'p{L}', ['p{L}']);
}

/// Groups that change the flags, and names for several groups.
void _checkGroups() {
  _check('(?i:a)b', '', 'AB Ab', ['Ab']);
  _check('(?-i:a)b', 'i', 'AB aB', ['aB']);
  _check('a(?i:b(?-i:c))d', '', 'aBCd aBcD aBcd', ['aBcd']);
  _check('(?s:.)(?-s:.)', '', '\n\n\nx', ['\nx']);
  _check(r'(?m:^b$)', '', 'a\nb\nc', ['b']);
  _check('(?:^b\B)|(?-m:^c)|^d', 'm', 'a\nb\nc\nd', ['d']);
  _check(r'(?ims-:A.^b)', '', 'xa\nB', ['a\nB']);
  _check(r'(a)(?i:\1)\1', '', 'aAA aAa', ['aAa', 'a']);
  _check(r'(?i:\b)k', 'u', '\u212ak k', ['k']);
  _check(r'(?i:\w)\w', 'u', '\u212a\u212a \u212aa', ['\u212aa']);
  final date = RegExp(r'(?<y>\d{4})-(?<m>\d\d)|(?<m>\d\d)/(?<y>\d{4})');
  for (final text in ['2026-12', '12/2026']) {
    final match = date.firstMatch(text)!;
    expect(match.groupNames, ['y', 'm']);
    expect([match.namedGroup('y'), match.namedGroup('m')], ['2026', '12']);
  }
  _check(r'(?:(?<a>x)|(?<a>y)|z)\k<a>w', '', 'xyw zw', ['zw', null, null]);
  _check(r'(?:(?:(?<a>x)|(?<a>y)|z)\k<a>)*', '', 'xxyyz', [
    ...['xxyyz', null, null],
  ]);
  _check(r'(?<=\k<a>(?:(?<a>x)|(?<a>y)))w', '', 'xyw yyw', ['w', null, 'y']);
}

void _checkErrors() {
  for (final source in [
    ...['(', ')', '[', '[b-a]', '*', 'a**', '{1}', 'a{2,1}', r'\', '(?a)'],
    ...['(?<a', '(?<a>)(?<a>)', '(?<1>)', r'(?<a>)\k<b>', r'(?<a>)\k'],
    ...['(?<=a)*', r'(?<>a)', 'x{1}{1}'],
    ...['(?-:a)', '(?ii:a)', '(?i-i:a)', '(?i-ss:a)', '(?u:a)', '(?i)a', '(?'],
    ...['(?<a>(?<a>))', '(?:(?<a>)|b)(?<a>)', '(?<a>)(?:b|(?<a>))'],
  ]) {
    expect(() => RegExp(source), throwsFormatException, reason: source);
  }
  for (final source in [
    ...['{', '}', ']', r'\1', r'\a', r'\-', r'\01', r'\c1', r'\x1', r'\u{'],
    ...[r'\u{110000}', r'[\w-z]', '(?=a)*', r'\p{Nothing}', r'\pL', 'a{1'],
    ...[r'\p{sc=}', r'\k<a>', r'[\1]'],
  ]) {
    expect(
      () => RegExp(source, unicode: true),
      throwsFormatException,
      reason: source,
    );
  }
}

void _checkMembers() {
  final date = RegExp(r'(?<year>\d{4})-(?<month>\d\d)(?<rest>x)?');
  final match = date.firstMatch('on 2026-12.')!;
  expect((match.start, match.end, match.groupCount), (3, 10, 3));
  expect(match.groupNames, ['year', 'month', 'rest']);
  expect(match.namedGroup('month'), '12');
  expect(match.namedGroup('rest'), isNull);
  expect(() => match.namedGroup('day'), throwsArgumentError);
  expect(() => match.group(4), throwsRangeError);
  expect(match.groups([2, 1]), ['12', '2026']);
  expect(match.pattern, same(date));

  Iterable<int> starts(RegExp pattern, String input, [int start = 0]) =>
      pattern.allMatches(input, start).map((match) => match.start);
  expect(starts(RegExp('a*'), 'baac'), [0, 1, 3, 4]);
  expect(starts(RegExp('(?:)', unicode: true), '\u{1f600}a'), [0, 2, 3]);
  expect(starts(RegExp(r'\B', unicode: true), '\u{1f600}'), [0, 2]);
  // The place inside of a character is that character.
  final any = RegExp('.', unicode: true);
  final inside = any.matchAsPrefix('\u{1f600}', 1)!;
  expect((inside.start, inside.end), (0, 2));
  expect(starts(any, 'a\u{1f600}b', 2), [1, 3]);
  expect('a\u{1f600}b'.indexOf(any, 2), 2);
  expect(starts(RegExp('^a'), 'aaa', 1), isEmpty);
  expect(starts(RegExp('(?<=a)a'), 'aaa', 1), [1, 2]);
  expect(() => RegExp('a').allMatches('a', 2), throwsRangeError);

  expect(RegExp('b').matchAsPrefix('ab'), isNull);
  expect(RegExp('b').matchAsPrefix('ab', 1)!.start, 1);
  expect(RegExp('b+').stringMatch('abb'), 'bb');
  expect(RegExp('b').hasMatch('a'), isFalse);
  expect('a1b22'.replaceAll(RegExp(r'\d+'), '-'), 'a-b-');
  expect('a, b;c'.split(RegExp(r'[,;]\s*')), ['a', 'b', 'c']);
  expect(
    RegExp.escape(r'a.b*(c)[d]{e}^$|\?+'),
    r'a\.b\*\(c\)\[d\]\{e\}\^\$\|\\\?\+',
  );
  const plain = 'a-b/c';
  expect(RegExp.escape(plain), same(plain));
}

/// A choice for each character needs no stack of calls.
void _checkLong() {
  final text = '${'ab' * 100000}c';
  expect(RegExp('(?:a|b)*c').firstMatch(text)!.end, text.length);
  expect(RegExp('(?:ab|b)*?c').firstMatch(text)!.end, text.length);
  // Each 'a' matches both branches. Which one matched cannot affect the end.
  _check(r'^(?:[a-z]|[a-f])+$', '', "${'a' * 64}!", null);
}

void main() {
  test('choices', _checkChoices);
  test('prefix misses and backtracking preserve earlier captures', () {
    final pattern = RegExp(r'(?:(a+)(b)|c(d))e');
    final first = pattern.matchAsPrefix('!aabe', 1)!;
    expect(pattern.matchAsPrefix('xyz'), isNull);
    expect(pattern.matchAsPrefix('aab', 3), isNull);
    expect(pattern.matchAsPrefix('aabx'), isNull);
    final second = pattern.matchAsPrefix('cde')!;
    expect(second.groups([0, 1, 2, 3]), ['cde', null, null, 'd']);
    expect(first.groups([0, 1, 2, 3]), ['aabe', 'aa', 'b', null]);
    expect(RegExp('a?').matchAsPrefix('', 0)![0], '');
  });
  test('repeats', _checkRepeats);
  test('conditions', _checkConditions);
  test('characters', _checkCharacters);
  test('case', _checkCase);
  test('Unicode', _checkUnicode);
  test('old syntax', _checkOldSyntax);
  test('groups', _checkGroups);
  test('errors', _checkErrors);
  test('members', _checkMembers);
  test('long texts', _checkLong);
}
