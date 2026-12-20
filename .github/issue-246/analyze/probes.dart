import 'dart:io';
import 'dart:math' show max;

import 'common.dart';

final statements = File('$root/proof/Squares.lean').readAsLinesSync().toSet();

final table = Csv('probes', [
  'host',
  'suite',
  'program',
  'policy',
  'implementation',
  'input',
  'CPUs',
  'create',
  'joins',
  'thread_intervals_ns',
  'max_overlap_lower_bound_ns',
  'exit',
  'stdout',
]);

void record(Sample host, Row r) {
  final caseName =
      r['probe'] ??
      (r['budget'] != null
          ? '${r["budget"]}-${r["phase"]}'
          : r['hot'] == true
          ? 'pair-1600'
          : 'pair-160');
  final env = (r['env'] ?? <String, dynamic>{}) as Row;
  final diag = r['stderr'] as String;
  final joins = RegExp(
    r'^joined (\d+) (\d+) (\d+)$',
    multiLine: true,
  ).allMatches(diag).toList();
  int maximum = 0;
  final intervals = <String>[];
  for (final join in joins) {
    final values = [for (int i = 1; i <= 3; i++) int.parse(join[i]!)];
    final [a, b, w] = values;
    maximum = max(maximum, a + b - w);
    intervals.add(values.join('/'));
  }
  final failed = env.containsKey('FAIL_CREATE');
  final path = (r['observed'] ?? r['file']) as String? ?? '';
  final impl = path.endsWith('-c')
      ? 'C'
      : path.endsWith('-assembly')
      ? 'assembly'
      : 'dartc';
  final input = r['n'] ?? (r['args'] as List).join(' ');
  require(joins.length == r['joins'] && r['exit'] == 0, r);
  if (host.suite == 'crossover' || host.suite == 'budget') {
    final answer = (r['stdout'] as String).trim().split('\n').last;
    final count = r['hot'] == true ? 1600 : 160;
    require(
      statements.contains('#guard pairResult $input $count == ($answer)'),
      r['stdout'],
    );
  }
  if (r.containsKey('lowerBoundNs')) require(r['lowerBoundNs'] == maximum, r);
  if (failed) require(diag.contains('create failed') && joins.isEmpty, r);
  if (r['policy'] == '0') require(joins.isEmpty, r);
  if (caseName == 'loops' || caseName == 'foreign') {
    final args = r['args'] as List;
    final parallel =
        args.first == '24000000' &&
        args.length == (caseName == 'loops' ? 2 : 1);
    if (parallel &&
        !failed &&
        r['policy'] != '0' &&
        !env.containsKey('TEST_CPUS')) {
      require(maximum > 0, r);
    }
    if (!parallel) require(joins.isEmpty, r);
  }
  table.add([
    host.host,
    host.suite,
    caseName,
    r['policy'] ??
        (impl == 'dartc'
            ? 'auto'
            : r['budget'].endsWith('-worker')
            ? '1,none'
            : '0'),
    impl,
    input,
    env['TEST_CPUS'] ?? 'host',
    failed ? 'forced failure' : 'normal',
    joins.length,
    intervals.join(' '),
    maximum,
    r['exit'],
    r['stdout'],
  ]);
}

void probes({bool complete = false, Reader read = hosts}) {
  for (final suite in ['parallel', 'crossover', 'budget']) {
    for (final host in read(suite, complete: complete)) {
      final rows = host.rows('native');
      final cases = rows.where(
        (r) =>
            r['probe'] != null || r['observed'] != null || r['budget'] != null,
      );
      for (final r in cases) {
        record(host, r);
      }
      require(
        cases.length ==
            (suite == 'parallel'
                ? 56
                : suite == 'budget'
                ? 24
                : 72),
        [host.host, cases.length],
      );
    }
  }
  table.save();
}

void main() {
  probes();
}
