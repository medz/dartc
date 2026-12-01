@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(6)
library;

import 'dart:math';

import 'package:test/test.dart';

import '../support/programs.dart';

void main() {
  test('method instantiation short-circuits at the first null receiver', () async {
    final source = StringBuffer(_receiver)..writeln('void main() {');
    final expected = <String>[];
    for (final (type, sample) in [
      ('int', '7'),
      ('String', "'s'"),
      ('List<int>', '<int>[7]'),
      ('(int, bool)', '(7, true)'),
      ('int?', 'null'),
    ]) {
      for (var depth = 0; depth <= 3; depth++) {
        for (final explicit in [true, false]) {
          final chain = List.filled(depth, '?.child').join();
          final types = explicit ? '<$type>' : '';
          final binding = explicit
              ? 'final f'
              : 'final $type Function($type)? f';
          source.writeln('''
            for (var length = -1; length <= $depth; length++) {
              starts = getters = arguments = calls = 0;
              final $type sample = $sample;
              $binding = start(length)$chain?.m$types;
              final result = f?.call(argument<$type>(sample));
              print([starts, getters, arguments, calls, f == null, f != null && result == sample]);
            }
          ''');
          for (var length = -1; length <= depth; length++) {
            final available = length >= depth;
            final n = available ? 1 : 0;
            expected.add(
              '[1, ${min(depth, length + 1)}, $n, $n, ${!available}, $available]',
            );
          }
        }
      }
    }
    // #57 extends null shorting over explicit type arguments. The official
    // Dart 3.14 front end rejects that spelling before the program can run.
    await checkGenerated((source..writeln('}')).toString(), expected);
  });
}

const _receiver = '''
int starts = 0, getters = 0, arguments = 0, calls = 0;
class Receiver(final int remaining) {
  Receiver? get child {
    getters++;
    return remaining == 0 ? null : Receiver(remaining - 1);
  }
  T m<T>(T value) { calls++; return value; }
}
Receiver? start(int length) { starts++; return length < 0 ? null : Receiver(length); }
T argument<T>(T value) { arguments++; return value; }
''';
