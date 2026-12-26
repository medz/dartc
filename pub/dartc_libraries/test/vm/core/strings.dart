import 'dart:core';
import 'dart:math';

import 'package:dartc_libraries/core/core.dart';
import 'package:test/test.dart';

/// Pieces that differ in width, in case and in how often their units repeat.
final _pieces = [
  'a', 'b', 'ab', 'aab', 'abcdefgh', 'ABCDEFGHI', ' ', '\u00e9', '\u00ff', //
  '\u0100', '\u4e00', '\ud834\udd1e', '\ud834', '\udd1e', '', 'x' * 20,
];

final _random = Random(1);

String _text(int pieces) => [
  for (var i = _random.nextInt(pieces + 1); i > 0; i--)
    _pieces[_random.nextInt(_pieces.length)],
].join();

/// A user's pattern, which matches as [_text] does.
final class _Wrapped implements Pattern {
  final Pattern _pattern;

  _Wrapped(this._pattern);

  @override
  Iterable<Match> allMatches(String string, [int start = 0]) =>
      _pattern.allMatches(string, start);
  @override
  Match? matchAsPrefix(String string, [int start = 0]) =>
      _pattern.matchAsPrefix(string, start);
}

/// Compares each operation with one that follows its definition unit by unit.
void _checkSearch() {
  // A short match can cross a word boundary and end in a zero unit.
  expect(indexOfText('1234567x\x00z', 'x\x00', 0), 7);
  expect(lastIndexOfText('雪雨風雲\x00', '雨風雲\x00', 1), 1);

  for (var i = 0; i < 20000; i++) {
    final text = _text(12), part = _text(2);
    final units = text.codeUnits, wanted = part.codeUnits;
    bool isAt(int at) =>
        at + wanted.length <= units.length &&
        text
            .substring(at, at + wanted.length)
            .codeUnits
            .indexed
            .every((unit) => unit.$2 == wanted[unit.$1]);
    final start = _random.nextInt(text.length + 1);
    final places = [
      for (var at = 0; at <= text.length; at++)
        if (isAt(at)) at,
    ];
    final next = places.where((at) => at >= start);
    final last = places.where((at) => at <= start);
    expect(indexOfText(text, part, start), next.isEmpty ? -1 : next.first);
    expect(lastIndexOfText(text, part, start), last.isEmpty ? -1 : last.last);
    expect(
      lastIndexOfMatch(text, _Wrapped(part), start),
      last.isEmpty ? -1 : last.last,
    );
    final other = _random.nextBool() ? String.fromCharCodes(units) : _text(12);
    final common = Iterable<int>.generate(min(text.length, other.length))
        .takeWhile((i) => text.codeUnitAt(i) == other.codeUnitAt(i))
        .length;
    final order = common == text.length || common == other.length
        ? text.length - other.length
        : text.codeUnitAt(common) - other.codeUnitAt(common);
    expect(compareText(text, other).sign, order.sign);
    expect(textEquals(text, other), order == 0);
    if (order == 0) expect(textHash(text), textHash(other));
    final end = start + _random.nextInt(text.length - start + 1);
    expect(textBetween(text, start, end), text.substring(start, end));
    expect(joinTwo(text, other), text + other);
    expect(repeatedText(part, i % 5 - 1), part * (i % 5 - 1));
    expect(textOfCodes(text.runes.toList(), 0, null), text);
    expect(textOfCodes(units, start, end), text.substring(start, end));
    expect(textOfCodes(text.runes, 0, null), text);
  }
}

void _checkReplace() {
  for (var i = 0; i < 5000; i++) {
    final text = _text(12), part = _text(1), to = _text(2);
    final pattern = _Wrapped(part);
    final matches = part.allMatches(text);
    expect(
      [for (final match in textMatches(text, part, 0)) (match.start, match[0])],
      [for (final match in matches) (match.start, match[0])],
    );
    final expected = StringBuffer();
    var written = 0;
    for (final match in matches) {
      expected.write(text.substring(written, match.start));
      expected.write(to);
      written = match.end;
    }
    expected.write(text.substring(written));
    expect(replaceText(text, part, to), '$expected');
    expect(replaceMatches(text, pattern, (_) => to), '$expected');
    expect(replaceFirstText(text, part, to, 0), text.replaceFirst(part, to));
    if (part.isEmpty) continue;
    expect(splitAtText(text, part).join(part), text);
    expect(splitAtMatches(text, pattern), splitAtText(text, part));
    expect(
      splitMapJoin(text, pattern, (match) => to, (rest) => '<$rest>'),
      '<${splitAtText(text, part).join('>$to<')}>',
    );
  }
}

void _checkSplit() {
  // The examples of String.split.
  final stars = RegExp('b*');
  expect(splitAtMatches('abba', stars), ['a', 'a']);
  expect(splitAtMatches('abb', stars), ['a', '']);
  expect(splitAtMatches('', stars), isEmpty);
  expect(splitAtMatches('', _Wrapped('a')), ['']);
  expect(splitAtMatches('abbaa', _Wrapped('a')), ['', 'bb', '', '']);
  expect(splitAtText('Hello world!', ' '), ['Hello', 'world!']);
}

void _checkCase() {
  expect(
    upperCase('straße \u{10428}\u01c6\u00ff\u00b5'),
    'STRAßE \u{10400}\u01c4\u0178\u039c',
  );
  expect(lowerCase('\u0130\u212a\u{10400}\u03a3\u1e9e'), 'ik\u{10428}\u03c3ß');
  // Each character by itself, next to those of other ranges, and by halves.
  for (final step in [1, 0x35, 0x1003]) {
    final codes = [
      for (var i = 0, code = 0; i < 0x20000; i++, code += step)
        if (code & 0x1ffff case final c when c & 0x1f800 != 0xd800) c,
    ];
    final text = String.fromCharCodes(codes);
    String each(String Function(String text) change) =>
        [for (final code in codes) change(String.fromCharCode(code))].join();
    expect(upperCase(text), each(upperCase));
    expect(lowerCase(text), each(lowerCase));
  }
  expect(lowerCase('\ud801\u0410\udc00\ud801'), '\ud801\u0430\udc00\ud801');
  expect(lowerCase('\u212a'), 'k');
  for (final text in ['lower é', '\ud834', '']) {
    expect(identical(lowerCase(text), text), isTrue);
  }
  for (var length = 0; length < 40; length++) {
    final text = String.fromCharCodes([
      for (var i = 0; i < length; i++) (i * 37 + length) % 128,
    ]);
    expect(upperCase(text), text.toUpperCase());
    expect(lowerCase(text), text.toLowerCase());
  }
}

void _checkBuffer() {
  for (var i = 0; i < 2000; i++) {
    final buffer = StringBuffer(), parts = <Object?>[];
    for (var j = _random.nextInt(20); j > 0; j--) {
      final part = switch (_random.nextInt(4)) {
        0 => _random.nextInt(1 << 32) - (1 << 31) >> _random.nextInt(32),
        1 => null,
        _ => _text(j.isEven ? 5 : 40),
      };
      parts.add(part);
      buffer.write(part);
    }
    expect('$buffer', parts.join());
    expect(buffer.length, parts.join().length);
    buffer.clear();
    expect(buffer.isEmpty && '$buffer' == '', isTrue);
    buffer
      ..writeCharCode(0x41)
      ..writeCharCode(0x1d11e)
      ..writeAll([1, 'b', null], ', ')
      ..writeln();
    expect('$buffer', 'A\u{1d11e}1, b, null\n');
  }
  expect(() => StringBuffer().writeCharCode(0x110000), throwsRangeError);
}

void _checkRunes() {
  for (var i = 0; i < 2000; i++) {
    final text = _text(6), expected = text.runes.toList();
    expect(Runes(text).toList(), expected);
    if (expected.isNotEmpty) expect(Runes(text).last, expected.last);
    final back = RuneIterator.at(text, text.length);
    for (final rune in expected.reversed) {
      expect(back.movePrevious(), isTrue);
      expect(back.current, rune);
    }
    expect(back.movePrevious(), isFalse);
    expect(back.current, -1);
    expect(back.rawIndex, -1);
    expect(back.currentSize, 0);
  }
  expect(() => RuneIterator.at('\u{1d11e}', 1), throwsArgumentError);
  final runes = RuneIterator('a\u{1d11e}')..rawIndex = 1;
  expect((runes.current, runes.currentSize), (0x1d11e, 2));
  expect(runes.currentAsString, '\u{1d11e}');
  expect(() => runes.rawIndex = 3, throwsRangeError);
  expect(() => codeUnits('ab')[0] = 1, throwsUnsupportedError);
  expect(codeUnits('ab'), [0x61, 0x62]);
}

void main() {
  test('search, comparison and copies', _checkSearch);
  test('replacements and matches', _checkReplace);
  test('split at empty matches', _checkSplit);
  test('letters change their case one by one', _checkCase);
  test('a buffer holds what was written', _checkBuffer);
  test('runes in both directions', _checkRunes);
}
