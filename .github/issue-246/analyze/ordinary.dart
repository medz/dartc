import 'common.dart';
import 'images.dart' show bytes, total, text, retained;
import 'metrics.dart';
import 'self.dart' show policies;

final table = Csv('ordinary', [
  'host',
  'compiler',
  'policy',
  'runs',
  'wall_ns',
  'spread_ns',
  'inner_ms',
  'outer_less_inner_ms',
  'cpu_us',
  'user_us',
  'system_us',
  'peak_B',
  'median_rss_B',
  'minor_faults',
  'compiler_text_B',
  'compiler_retained_B',
  'compiler_B',
  'compiler_sha256',
  'output_B',
  'output_sha256',
  'cost_pct',
  'noise_pct',
  'vs_serial',
  'slower_pairs',
  'median_paired_delta_ns',
  'throttled_us',
]);

int? throttled(Row r) {
  int? stamp(String content) => int.tryParse(
    RegExp(
          r'^throttled_usec (\d+)$',
          multiLine: true,
        ).firstMatch(content)?[1] ??
        '',
  );
  final before = stamp(r['cpuBefore']), after = stamp(r['cpuAfter']);
  if (before == null || after == null) return null;
  require(after >= before, r['command']);
  return after - before;
}

void summary(
  Sample host,
  List<Row> rows,
  Row image,
  List<Series> arms,
  Series arm,
) {
  final events = arm.events;
  final stats = classify(arms.first, arm, arms.last);
  final inner = [for (final e in rows) (e['inner_s'] * 1000).round() as int];
  final sections = bytes(host, image);
  final pairs = [
    for (final (i, p) in events.indexed) p.ns - arms.first.events[i].ns,
  ];
  final delays = rows.map(throttled).whereType<int>().toList();
  require(
    events.length == 11 &&
        inner.length == 11 &&
        (delays.isEmpty || delays.length == 11),
    arm.arm,
  );
  table.add([
    host.host,
    arm.arm,
    policies[arm.arm],
    events.length,
    arm.center,
    arm.width,
    median(inner),
    median([
      for (final (i, p) in events.indexed) (p.ns / 1000000).round() - inner[i],
    ]),
    median(events.map((p) => p.user + p.sys)),
    median(events.map((p) => p.user)),
    median(events.map((p) => p.sys)),
    arm.rss,
    median(events.map((p) => p.rss)),
    median(events.map((p) => p.faults)),
    total(sections, text),
    total(sections, retained),
    image['size'],
    image['sha256'],
    rows.first['size'],
    rows.first['sha256'],
    if (arm == arms.first) null else stats.cost.toStringAsFixed(4),
    if (arm == arms.first) null else stats.band.toStringAsFixed(4),
    if (arm == arms.first) null else stats.verdict,
    pairs.where((e) => e > 0).length,
    median(pairs),
    delays.isEmpty ? null : delays.reduce((a, b) => a + b),
  ]);
}

void main() => ordinary(hosts('ordinary', complete: true).single);

void ordinary(Sample host) {
  final all = host.rows('native');
  final rejected = all.singleWhere((e) => e['strict'] == 1);
  require(rejected['stderr'].contains('Not supported yet:'), host.path);
  final ready = <String, Row>{
    for (final e in all)
      if (e['compiler'] != null) e['compiler']: e,
  };
  final expected = ready['auto']!;
  require(
    ready.length == 3 &&
        host
            .text('prepare.log')
            .contains('${expected["sha256"]}  build/dartc\n'),
    host.path,
  );
  ready['control'] = ready['serial']!;
  final rows = all.where((e) => e['index'] != null).toList();
  require(rows.length == 48, rows.length);
  final seen = <String>{};
  for (final (i, r) in rows.indexed) {
    final n = i ~/ 4;
    final j = n.isEven ? i % 4 : 3 - i % 4;
    final k = policies.keys.elementAt((n ~/ 2 + j) % 4);
    final binary = k == 'control' ? 'control-copy' : k;
    final command = r['command'] as List;
    final file = command.last as String;
    require(
      r['arm'] == k &&
          r['index'] == n &&
          r['code'] == 0 &&
          command.first == 'build/dartc-build' &&
          command[2].endsWith('/build/$binary') &&
          seen.add(file) &&
          r['input'] == ready[k]!['sha256'] &&
          r['size'] == expected['size'] &&
          r['sha256'] == expected['sha256'] &&
          r['stdout'].startsWith(host.text('build.txt').split('\n').first) &&
          r['inner_s'] > 0,
      file,
    );
  }
  final arms = <Series>[];
  final timed = <String, List<Row>>{};
  for (final arm in policies.keys) {
    final data = timed[arm] = rows
        .where((e) => e['arm'] == arm && e['index'] != 0)
        .toList();
    arms.add(Series(arm, data.map(readEvent).toList(), null, null));
  }
  for (final arm in arms) {
    summary(host, timed[arm.arm]!, ready[arm.arm]!, arms, arm);
  }
  table.save();
}
