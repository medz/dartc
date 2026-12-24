// A RegExp that was made before may share what it was compiled to with the
// ones like it. None of them can tell.

import 'dart:isolate';

/// The flags change what matches, whichever of the patterns came first.
void _checkFlags() {
  const source = '^a.(?<last>[ß-ÿ]|\\u{62})\$';
  const input = 'x\nA\nÿ';
  for (var round = 0; round < 2; round++) {
    for (var flags = 0; flags < 16; flags++) {
      final pattern = RegExp(
        source,
        multiLine: flags & 1 != 0,
        caseSensitive: flags & 2 == 0,
        unicode: flags & 4 != 0,
        dotAll: flags & 8 != 0,
      );
      assert(pattern.isMultiLine == (flags & 1 != 0));
      assert(pattern.isCaseSensitive == (flags & 2 == 0));
      assert(pattern.isUnicode == (flags & 4 != 0));
      assert(pattern.isDotAll == (flags & 8 != 0));
      // Lines, either case and a dot that takes a line end are all needed.
      assert(pattern.hasMatch(input) == (flags & 11 == 11), '$flags');
      // Only a Unicode pattern reads \u{62} as b.
      assert(pattern.hasMatch('a-b') == (flags & 4 != 0), '$flags');
    }
  }
}

/// Matching again with the same source while a match of it is being read.
String _nested(String text) => text.replaceAllMapped(
  RegExp(r'\((?<inner>(?:[^()]|\([^()]*\))*)\)'),
  (match) {
    final inner = (match as RegExpMatch).namedGroup('inner')!;
    final result = '[${_nested(inner)}]';
    assert(match.namedGroup('inner') == inner);
    assert(match.groupNames.single == 'inner');
    return result;
  },
);

void _checkReentry() {
  assert(_nested('(a(b)c)(d)') == '[a[b]c][d]');
  final outer = RegExp(r'(\d)');
  for (final match in outer.allMatches('123')) {
    final other = RegExp(r'(\d)').firstMatch('9')!;
    assert(other[1] == '9' && '123'.contains(match[1]!));
  }
}

/// More patterns than are kept, made and used in turn.
void _checkMany() {
  final kept = RegExp('^n0=(\\d+)\$');
  for (var round = 0; round < 3; round++) {
    for (var i = 0; i < 200; i++) {
      final pattern = RegExp('^n$i=(\\d+)\$');
      assert(pattern.pattern == '^n$i=(\\d+)\$');
      assert(pattern.firstMatch('n$i=$round')![1] == '$round');
      assert(!pattern.hasMatch('n${i + 1}=$round'));
    }
  }
  assert(kept.firstMatch('n0=7')![1] == '7');
}

/// A pattern that is not in the syntax fails each time.
void _checkFailure() {
  for (var i = 0; i < 2; i++) {
    try {
      // ignore: valid_regexps, the failure is what is checked
      RegExp('(');
      assert(false);
    } on FormatException catch (error) {
      assert(error.source == '(');
    }
  }
}

void _checkAll() {
  _checkFlags();
  _checkReentry();
  _checkMany();
  _checkFailure();
}

Future<void> main() async {
  _checkAll();
  await Future.wait([for (var i = 0; i < 4; i++) Isolate.run(_checkAll)]);
  _checkAll();
}
