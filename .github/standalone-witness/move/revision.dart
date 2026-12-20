import 'dart:io';

import '../../../bench/answers.dart';
import '../../../bench/compare.dart' hide main;
import '../../control/native.dart';
import '../../control/observe.dart';
import 'run.dart' show dir, inspect, oracle, policies;

void main(List<String> options) {
  final smoke = options.contains('--smoke');
  final scratch = Directory('$dir/revision')..createSync(recursive: true);
  if (!smoke) prepare();
  final before = Directory('$dir/prior').absolute;
  final cases = [
    (67, 1, 1),
    (65, 1, 2),
    (61, 1, 0),
    (6291463, 49, 1),
    (9437215, 35, 2),
    (4194277, 51, 0),
    (4194329, 47, 0),
    (8388737, 41, 0),
  ];
  for (final policy in policies) {
    for (final named in [false, true]) {
      final tag = named ? 'app-' : 'stripped-';
      final path = '$dir/$tag$policy';
      final base = '${before.path}/$tag$policy';
      final old = image(base), candidate = image(path);
      note({
        'mode': policy,
        'named': named,
        'old': old,
        'candidate': candidate,
      });
      check((candidate['size'] as int) <= (old['size'] as int), [path, 'file']);
      check((candidate['text'] as int) <= (old['text'] as int), [path, 'text']);
      if (policy == '0') check(old['sha256'] == candidate['sha256'], path);
    }
  }
  for (final (n, times, mode) in cases) {
    final args = ['$n', '$times', '$mode'], want = oracle(n, times, mode);
    final expected = ExpectedOutput(want);
    final split = mode == 0 && n >= 4194304;
    final names = [
      'leaf-0',
      if (split) 'leaf-1',
      'stripped-auto',
      'stripped-1,none',
    ];
    for (final policy in policies) {
      inspect(policy, args, want, sampled: true);
    }
    for (final name in names) {
      final old = '${before.path}/$name', current = '$dir/$name';
      for (final binary in [old, current]) {
        final r = observe([binary, ...args]);
        check(r.code == 0 && r.out == want && r.err.isEmpty, [binary, r]);
        note({
          'path': binary,
          'args': args,
          'expected': want,
          'result': r.out,
          'code': r.code,
        });
      }
      if (smoke) continue;
      for (final hot in [false, true]) {
        final key = 'revision-$name-$mode-$n-$times-' + (hot ? 'hot' : 'whole');
        compareExecutables(
          key,
          old,
          current,
          args,
          expected,
          scratch,
          runs: 18,
          work: n * times,
          nativeTimer: timerFor(hot),
        );
      }
    }
    for (final policy in policies) {
      inspect(policy, args, want, sampled: true);
    }
  }
}
