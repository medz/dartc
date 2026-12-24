// [startsWith](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/string.dart#L279-L305) looks for a
// match at the index, which must be from 0 to the length. It asks a pattern
// that is no string to [match there](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/pattern.dart#L39-L55).

final class Asked(final String text) implements Pattern {
  final asked = <String>[];

  @override
  Iterable<Match> allMatches(String string, [int start = 0]) =>
      throw StateError('not asked');

  @override
  Match? matchAsPrefix(String string, [int start = 0]) {
    asked.add('${string.length}@$start');
    return text.matchAsPrefix(string, start);
  }
}

/// The units are computed, so no string here is known before the program runs.
String shifted(String text, int by) =>
    String.fromCharCodes([for (final unit in text.codeUnits) unit + by]);

String asks(String text, Pattern pattern, int index) {
  try {
    return '${text.startsWith(pattern, index)}';
  } on RangeError {
    return 'range';
  }
}

void main(List<String> args) {
  final by = args.length;
  final plain = shifted('banana', by),
      wide = shifted('a\u6c34\u{1d11e}z', by),
      // The second half of one pair, then the first half of another.
      halves = shifted(
        '\udd1e\ud834',
        by,
      );
  for (final (text, pattern, index) in [
    (plain, 'ban', 0),
    (plain, 'Ban', 0),
    (plain, 'bax', 0),
    (plain, 'ana', 1),
    (plain, 'ana', 3),
    (plain, 'anan', 3),
    (plain, 'banana', 0),
    (plain, 'bananas', 0),
    (plain, '', 0),
    (plain, '', 6),
    (plain, 'a', 6),
    (plain, 'b', -1),
    (plain, '', 7),
    ('', '', 0),
    ('', 'a', 0),
    (wide, 'a\u6c34', 0),
    (wide, '\ud834', 2),
    (wide, '\u{1d11e}z', 2),
    (wide, '\udd1ez', 3),
    (wide, 'z', 4),
    (wide, 'a4', 0),
    (halves, '\udd1e', 0),
    (halves, '\ud834', 1),
    (halves, '\u{1d11e}', 0),
  ]) {
    final sought = shifted(pattern, by), asked = Asked(sought);
    final found = asks(text, sought, index);
    // Who refuses a wrong index is open, so only good ones count the calls.
    final custom = asks(text, asked, index);
    print('$found ${custom == found} ${found == 'range' ? '' : asked.asked}');
  }
  print(plain.startsWith(RegExp('^ana'), 1));
  print(plain.startsWith(RegExp('ana'), 1));
}
