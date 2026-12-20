import 'dart:io';

import '../bench/compare.dart' hide main;
import '../bench/answers.dart';
import 'control/native.dart';
import 'control/observe.dart';

void main() {
  final root = results.path;
  const n = 4000003;
  const expected = {
    'direct': -9223372036842775807,
    'record': -9223372036842775807,
    'step': 3 * (n - 2),
    'called': 3 * (n - 2),
    'narrow': -2147483648 + 3 * n - 8,
    'lists': 8 * (1333333000 + 10201),
  };
  final scratch = Directory.systemTemp.createTempSync('exports-');
  try {
    for (final kind in ['object', 'static', 'shared']) {
      final before = '$root/baseline/$kind/repeat';
      final after = '$root/$kind/dartc/repeat';
      for (final MapEntry(key: test, value: value) in expected.entries) {
        for (final hot in [false, true]) {
          final id = 'entry-$kind-$test-${hot ? 'hot' : 'whole'}';
          compareExecutables(
            id,
            before,
            after,
            [test],
            ExpectedOutput('1\n$value\n'),
            scratch,
            work: test == 'lists' ? 8 : n,
            nativeTimer: timerFor(hot),
          );
        }
      }
    }
  } finally {
    scratch.deleteSync(recursive: true);
  }
}
