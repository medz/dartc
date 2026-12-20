import 'dart:io';

import '../../../bench/compare.dart' hide main;
import '../../control/native.dart';
import '../../control/observe.dart';

void main() {
  prepare();
  final dir = File.fromUri(Platform.script).parent.absolute.path;
  for (final name in ['void', 'typed', 'pair']) {
    for (final mode in [
      'default',
      'strict',
      'plain',
      'serial',
      'parallel',
      'fixed',
      'named',
    ]) {
      final file = '$dir/$name-$mode';
      note({'arm': '$name-$mode', ...image(file)});
      final r = observe([file, '7']);
      check(
        r.code == 0 &&
            r.err == '' &&
            r.out == (name == 'pair' ? '1\n7\n' : '1\n2\n'),
        [file, r],
      );
    }
  }
  for (final n in [0, 1, 32771]) {
    for (final hot in [false, true]) {
      for (var rep = -1; rep < 11; rep++) {
        final r = observe(['$dir/pair-strict', '$n'], timer: timerFor(hot));
        check(r.code == 0 && r.err == '' && r.out == '1\n$n\n', [
          n,
          hot,
          rep,
          r,
        ]);
        recordMeasurement('calibrate', 'pair-$n-${hot ? 'hot' : 'whole'}', {
          'round': rep,
          'count': n,
          'exit': r.code,
          'stdout': r.out,
          'stderr': r.err,
          ...r.cost,
        });
      }
    }
  }
}
