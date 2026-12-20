import 'dart:io';
import 'dart:math';

import '../../control/native.dart';
import '../../control/observe.dart';

final dir = File.fromUri(Platform.script).parent.absolute.path;

String oracle(int n, int times, int mode) {
  int original(int i) => i % 4096 == 0 ? (19 + 73 * (i ~/ 4096)) % 256 : 0;
  var value = 0;
  for (var j = 1; j <= times; j++) {
    value += switch (mode) {
      0 => (j - 1) % 256,
      1 => original(max(0, n - j)),
      2 => original(min(n, j)),
      _ => throw ArgumentError(),
    };
  }
  return '1\n$value\n';
}

const policies = ['0', 'auto', '1,none'];
Arms arms(String name, int extra) =>
    (dartc: '$dir/$name', c: '$dir/c-$extra', assembly: '$dir/asm-$extra');

void inspect(
  String policy,
  List<String> args,
  String want, {
  int failAt = 0,
  bool sampled = false,
}) {
  final pieces = int.parse(args[0]) ~/ (2 * 1024 * 1024);
  final eligible = policy != '0' && args[2] == '0' && pieces >= 2;
  final limit = policy == 'auto' ? pieces - 1 : 1;
  final r = observe(
    ['$dir/watch', '$dir/app-$policy', ...args],
    env: {
      if (!sampled) 'TEST_CPUS': '3',
      if (failAt != 0) 'FAIL_CREATE': '$failAt',
    },
  );
  final joins = RegExp(
    r'^joined (\d+) (\d+) (\d+)$',
    multiLine: true,
  ).allMatches(r.err);
  final overlap = joins.fold<int>(
    0,
    (prev, m) =>
        max(prev, int.parse(m[1]!) + int.parse(m[2]!) - int.parse(m[3]!)),
  );
  note({
    'policy': policy,
    'args': args,
    'sampled': sampled,
    'failAt': failAt,
    'exit': r.code,
    'out': r.out,
    'err': r.err,
    'joins': joins.length,
    'overlap': overlap,
    'load': File('/proc/loadavg').readAsStringSync().trim(),
  });
  check(r.out == want && r.code == 0, r);
  if (failAt != 0) {
    check(
      r.err.startsWith('create failed') &&
          joins.length == (args[1] == '1' ? failAt - 1 : limit),
      r,
    );
  } else if (eligible) {
    check(
      sampled && policy == 'auto'
          ? joins.length <= limit
          : joins.length == limit,
      r,
    );
  } else {
    check(r.err.isEmpty, r);
  }
}

void main(List<String> options) {
  final smoke = options.contains('--smoke');
  if (!smoke) prepare();
  for (final file in [
    for (final kind in ['c', 'leaf', 'asm']) ...[
      '$kind.o',
      '$kind-0',
      '$kind-1',
    ],
    for (final policy in policies) 'app-$policy',
  ]) {
    note(image('$dir/$file'));
  }
  for (final n in [
    2,
    31,
    32,
    33,
    63,
    64,
    65,
    4096,
    4097,
    4194303,
    4194304,
    4194309,
  ]) {
    for (var mode = 0; mode < 3; mode++) {
      final args = ['$n', '9', '$mode'], want = oracle(n, 9, mode);
      verify(arms('leaf-0', 0), args, want);
      verify(arms('leaf-1', 1), args, want);
      for (final policy in policies) {
        inspect(policy, args, want);
        if (policy != '0' && n == 4194304 && mode == 0) {
          inspect(policy, ['$n', '1', '$mode'], oracle(n, 1, mode), failAt: 1);
          inspect(policy, args, want, failAt: 1);
        }
      }
    }
  }
  measure(smoke, options.contains('--long') ? 512 : 32);
}

void measure(bool smoke, int repeats) {
  for (final (n, times, mode) in [
    (73, 1, 1),
    (73, 1, 2),
    (73, 1, 0),
    (8388613, repeats, 1),
    (8388613, repeats, 2),
    (4194303, repeats, 0),
    (4194309, repeats, 0),
  ]) {
    final args = ['$n', '$times', '$mode'], want = oracle(n, times, mode);
    final split = mode == 0 && n >= 4194304;
    final work = n * times;
    for (final policy in policies) {
      inspect(policy, args, want, sampled: true);
    }
    for (final (name, extra) in [
      ('leaf-0', 0),
      if (split) ('leaf-1', 1),
      ('app-0', 0),
      ('app-auto', 0),
      if (split) ('app-auto', 1),
      ('app-1,none', split ? 1 : 0),
    ]) {
      final armsForCase = arms(name, extra);
      verify(armsForCase, args, want);
      final flags = [
        if (name.startsWith('app-')) ...[
          '--parallel=' + name.substring(4),
          '--report-backend',
          '--symbols',
        ] else
          'C caller of linuxByteTransfer',
        '-DEXTRA=$extra',
      ];
      for (final hot in [false, true]) {
        final id =
            'move-$name-$extra-$mode-$n-$times-' + (hot ? 'hot' : 'whole');
        print(id);
        if (smoke) {
          for (final path in [
            armsForCase.c,
            armsForCase.dartc,
            armsForCase.assembly,
          ]) {
            final r = observe([path, ...args], timer: timerFor(hot));
            check(r.out == want && r.code == 0 && r.err.isEmpty, [
              path,
              args,
              r,
            ]);
          }
        } else if (times == 1) {
          shortRun(id, armsForCase, args, want, hot, work: work);
        } else {
          compare(id, armsForCase, args, want, flags, work, hot);
        }
      }
    }
    for (final policy in policies) {
      inspect(policy, args, want, sampled: true);
    }
  }
}
