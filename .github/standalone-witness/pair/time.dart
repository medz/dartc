import 'dart:io';

import '../../../bench/compare.dart' hide main;
import '../../../bench/answers.dart';
import '../../control/native.dart';
import '../../control/observe.dart';

final dir = File.fromUri(Platform.script).parent.absolute.path;
final arms = (dartc: '$dir/pair-strict', c: '$dir/c', assembly: '$dir/asm');
const options = ['--only-ssa', '--report-backend'];

void main(List<String> arguments) {
  final smoke = arguments.contains('--smoke');
  if (!smoke) prepare();
  final all = [
    'c',
    'asm',
    if (!mac) 'host',
    'pair-strict',
    'pair-default',
    'pair-serial',
    'pair-fixed',
    'pair-parallel',
    'pair-plain',
    'pair-named',
    if (!smoke) ...['before', 'before-default'],
  ];
  verifyCalls(all);
  for (final n in [
    1,
    if (smoke)
      79
    else ...[
      if (!mac) ...[2053, 32771],
      600011,
      7100017,
    ],
  ]) {
    final args = ['$n'], expected = '1\n$n\n';
    verify(arms, args, expected);
    for (final hot in [false, true]) {
      final id = 'pair-$n-${hot ? 'hot' : 'whole'}';
      if (smoke) {
        for (final test in all) {
          final r = observe(['$dir/$test', ...args], timer: timerFor(hot));
          check(r.code == 0 && r.err.isEmpty && r.out == expected, [
            test,
            args,
            r,
          ]);
        }
        continue;
      }
      final tmp = Directory.systemTemp.createTempSync('lifetime-');
      try {
        for (final reference in ['before', if (!mac) 'host']) {
          final path = '$dir/$reference';
          if (hash(path) == hash(arms.dartc)) continue;
          compareExecutables(
            '$reference-$id',
            path,
            arms.dartc,
            args,
            ExpectedOutput(expected),
            tmp,
            nativeTimer: timerFor(hot),
            work: 2 * n,
            runs: n == 1 ? 88 : 12,
          );
        }
      } finally {
        tmp.deleteSync(recursive: true);
      }
      if (n == 1) {
        shortRun(id, arms, args, expected, hot, work: 2 * n, rounds: 88);
      } else {
        compare(id, arms, args, expected, options, 2 * n, hot);
      }
    }
  }
  if (!smoke && !mac) outside();
}

void outside() {
  final large = (
    dartc: '$dir/large-strict',
    c: '$dir/large-c',
    assembly: '$dir/large-asm',
  );
  for (final n in [1, 2053, 32771]) {
    final args = ['$n'], expected = '1\n$n\n';
    verify(large, args, expected);
    for (final hot in [false, true]) {
      final id = 'large-$n-${hot ? 'hot' : 'whole'}';
      if (n == 1) {
        shortRun(id, large, args, expected, hot, work: 2 * n, rounds: 88);
      } else {
        compare(id, large, args, expected, options, 2 * n, hot);
      }
    }
  }
}

void verifyCalls(List<String> all) {
  for (final name in all) {
    note({'image': name, ...image('$dir/$name')});
  }
  for (final (args, result) in <(List<String>, int)>[
    ([], -2),
    (['no'], -1),
    (['+'], -1),
    (['0'], 0),
    (['-1'], 0),
    (['-9223372036854775808'], 0),
    (['9223372036854775808'], -1),
    (['0xffffffffffffffff'], 0),
    (['0x10000000000000000'], -1),
    (['1'], 1),
    (['+00079', 'extra'], 79),
    (['0x1cf'], 463),
  ]) {
    final out = '1\n$result\n';
    for (final name in all) {
      final r = observe(['$dir/$name', ...args]);
      check(r.code == 0 && r.err.isEmpty && r.out == out, [name, args, r]);
      note({
        'arm': name,
        'args': args,
        'code': r.code,
        'stdout': r.out,
        'stderr': r.err,
        ...r.cost,
      });
    }
  }
}
