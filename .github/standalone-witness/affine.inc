import 'dart:io';

import '../../bench/answers.dart';
import '../../bench/compare.dart' hide main;
import 'native.dart';
import 'observe.dart';
import 'programs.dart' as programs;
import 'recheck.dart' show inspect;

void main() {
  prepare();
  for (final name in ['sum', 'record_sum']) {
    final dir = Directory('${results.path}/$name')..createSync();
    final source = File('${dir.path}/program.dart')
      ..writeAsStringSync(programs.dartHot(name, ''));
    final arms = programs.build(name, source.path, dir, true);
    inspect(source.path, arms.dartc);
    final parent = '${dir.path}/parent';
    for (final strict in [false, true]) {
      final path = strict ? parent : '$parent-default';
      command([
        '../base/build/dartc',
        source.path,
        '--report-backend',
        if (strict) '--only-ssa',
        '-o',
        path,
      ], backend: 'ssa');
      note({'compiler': 'parent', ...image(path)});
    }
    check(hash(parent) == hash('$parent-default'), name);
    for (final (seed, count) in [
      (-0x8000000000000000, 0),
      (0x7fffffffffffffff, 1),
      (-4294967297, 71),
      (-39766431231, 87109129),
    ]) {
      final args = ['$seed', '$count'];
      final answer = programs.answer(name, args, true);
      verify(arms, args, answer);
      final previous = observe([parent, ...args]);
      check(
        previous.code == 0 && previous.err == '' && previous.out == answer,
        [name, previous, answer],
      );
      if (count < 1000) continue;
      for (final hot in [false, true]) {
        final id = '$name-$count-${hot ? "hot" : "whole"}';
        compare(id, arms, args, answer, programs.flags, count, hot);
        compareExecutables(
          'parent-$id',
          parent,
          arms.dartc,
          args,
          ExpectedOutput(answer),
          dir,
          work: count,
          nativeTimer: timerFor(hot),
        );
      }
    }
  }
}
