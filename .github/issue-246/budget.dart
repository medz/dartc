import 'crossover.dart';
import 'native.dart';
import 'observe.dart';
import 'parallel.dart' show probes;

void inspect(String id, Arms arms, int n, String phase, int workers) {
  for (final (arm, file) in [
    ('dartc', arms.dartc),
    ('c', arms.c),
    ('assembly', arms.assembly),
  ]) {
    final r = observe([file, ...arguments(n)], env: probes);
    final joins = RegExp(
      r'^joined (\d+) (\d+) (\d+)$',
      multiLine: true,
    ).allMatches(r.err).length;
    note({
      'budget': id,
      'phase': phase,
      'n': n,
      'arm': arm,
      'file': file,
      'load': tool(['uptime']).trim(),
      'joins': joins,
      'stdout': r.out,
      'stderr': r.err,
      'exit': r.code,
    });
    check(r.code == 0 && r.out == expected(n, false), r);
    check(arm == 'dartc' ? joins <= 1 : joins == workers, [file, r.err]);
  }
}

void main() {
  prepare();
  final app = generate('test/parallel/pair.dart', 'auto', false);
  for (final (label, policy, workers) in [
    ('serial', '0', 0),
    ('worker', '1,none', 1),
  ]) {
    final arms = alternatives(app, policy, false);
    for (final n in [250000, 300000]) {
      final name = 'pair-$n-auto-160-whole-$label';
      final args = arguments(n), want = expected(n, false);
      verify(arms, args, want);
      inspect(name, arms, n, 'before', workers);
      compare(
        name,
        arms,
        args,
        want,
        ['--parallel=auto', '--only-ssa', '--report-backend'],
        160,
        false,
      );
      inspect(name, arms, n, 'after', workers);
    }
  }
}
