import 'abi.dart' show build;
import 'native.dart';

void main() {
  prepare();
  const upper = 9223372036854775807;
  const lower = -9223372036854775808;
  for (final name in ['direct', 'record', 'select']) {
    final arms = build(name, 'shared');
    for (final count in [1, 16384, 262147]) {
      final args = ['$upper', '1', '$count', '0'];
      // With y=1 the first call wraps. Select replaces that negative
      // result by 1. All later inputs stay away from signed overflow.
      final last = name == 'select' ? count : lower + (count - 1);
      final answer = '1\n$last\n';
      verify(arms, args, answer);
      for (final hot in [false, if (count > 1) true]) {
        final label = '$name-shared-$count-${hot ? "hot" : "whole"}';
        print(label);
        shortRun(label, arms, args, answer, hot, work: count, rounds: 88);
      }
    }
  }
}
