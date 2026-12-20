import 'dart:io';

import '../../../bench/compare.dart' hide main;
import '../../../bench/answers.dart';
import '../../control/native.dart';
import '../../control/observe.dart';

final dir = File.fromUri(Platform.script).parent.absolute.path;
final arms = (dartc: '$dir/strict', c: '$dir/c', assembly: '$dir/asm');

// Fixed literals and BigInt arithmetic are independent of the target parser.
String line(int value) => '1\n$value\n';

const examples = <(List<String>, int)>[
  ([], -2),
  (['-'], -1),
  (['1', ''], -1),
  (['1', '+'], -1),
  (['1', '0x'], -1),
  (['1', '-0X'], -1),
  (['1', '3a'], -1),
  (['1', '-0XFfG'], -1),
  (['1', '0x10000000000000000'], -1),
  (['1', '--1'], -1),
  (['1', '9223372036854775808'], -1),
  (['1', '-9223372036854775809'], -1),
  (['1', '١'], -1),
  (['0', 'invalid'], 0),
  (['-1', 'invalid'], 0),
  (['0xffffffffffffffff', 'bad'], 0),
  (['1'], 0),
  (['0x2', '-0XFFFFFFFFFFFFFFFF'], 2),
  (['1', '-9223372036854775808'], -9223372036854775808),
  (['1', '0xffffffffffffffff', '7'], 6),
  (['2', '9223372036854775807', '1'], 0),
  (['2', '+0000000000000000000000000000000001'], 2),
  (['3', '1', '2', '0x04', '-8', '10'], 27),
  (['2', '1', '2', '0x04', '-8', 'bad'], -1),
  (['2', '1', 'bad', '0x04', '-8', '10'], -1),
];

const decimal = [
  '0',
  '+5',
  '-937',
  '00025',
  '32768',
  '1234567890123456789',
  '9223372036854775807',
  '-9223372036854775808',
];
const hex = [
  '0x00',
  '0X05',
  '-0x3A9',
  '+0x0019',
  '0x8000',
  '0XFFFFFFFFFFFFFFFF',
  '0x7fffffffffffffff',
  '0x8000000000000000',
];

void main(List<String> opts) {
  final smoke = opts.contains('--smoke');
  if (!smoke) prepare();
  for (final arm in [
    'c',
    'asm',
    'default',
    'strict',
    'parallel',
    'fixed',
    'named',
    if (!smoke) ...['before', 'before-default'],
  ]) {
    note({'fileId': arm, ...image('$dir/$arm')});
  }
  for (final (args, result) in examples) {
    final expected = line(result);
    verify(arms, args, expected);
    for (final arm in [
      'default',
      'parallel',
      'fixed',
      'named',
      if (!smoke) 'before',
    ]) {
      final r = observe(['$dir/$arm', ...args]);
      check(r.code == 0 && r.out == expected && r.err.isEmpty, [args, r]);
      note({
        'image': arm,
        'args': args,
        'exit': r.code,
        'stdout': r.out,
        'stderr': r.err,
      });
    }
  }
  for (final rounds in [1, 200003]) {
    for (final (kind, values, sum) in [
      (
        'decimal',
        decimal,
        BigInt.parse('1234567890123456789') + BigInt.from(31860),
      ),
      ('hex', hex, BigInt.from(31859)),
      (
        'mixed',
        [...decimal, ...hex],
        BigInt.parse('1234567890123456789') + BigInt.from(63719),
      ),
    ]) {
      timed(
        kind,
        rounds,
        values,
        (sum * BigInt.from(rounds)).toSigned(64).toInt(),
        smoke,
      );
    }
  }
}

void timed(
  String kind,
  int rounds,
  List<String> values,
  int expected,
  bool smoke,
) {
  final want = line(expected), args = ['$rounds', ...values];
  final work = values.length * rounds;
  verify(arms, args, want);
  for (final hot in [false, true]) {
    final id = 'arguments-$kind-$rounds-${hot ? 'hot' : 'whole'}';
    print(id);
    if (smoke) {
      for (final f in [arms.c, arms.assembly, arms.dartc]) {
        final r = observe([f, ...args], timer: timerFor(hot));
        check(r.code == 0 && r.out == want && r.err.isEmpty, [args, r]);
      }
    } else {
      if (hash('$dir/before') != hash(arms.dartc)) {
        final tmp = Directory.systemTemp.createTempSync('revision-');
        try {
          compareExecutables(
            'revision-$id',
            '$dir/before',
            arms.dartc,
            args,
            ExpectedOutput(want),
            tmp,
            nativeTimer: timerFor(hot),
            work: work,
          );
        } finally {
          tmp.deleteSync(recursive: true);
        }
      }
      if (rounds == 1) {
        shortRun(id, arms, args, want, hot, work: work, rounds: 88);
      } else {
        compare(
          id,
          arms,
          args,
          want,
          ['--only-ssa', '--report-backend'],
          work,
          hot,
        );
      }
    }
  }
}
