import 'dart:math';

import 'common.dart';

num median(Iterable<int> values) {
  final a = values.toList()..sort();
  final sum = a[(a.length - 1) ~/ 2] + a[a.length ~/ 2];
  return sum.isEven ? sum ~/ 2 : sum / 2;
}

int spread(Iterable<int> values) {
  final a = values.toList()..sort();
  final trim = a.length < 4 ? 0 : 1;
  return a[a.length - trim - 1] - a[trim];
}

typedef Event = ({int ns, int rss, int user, int sys, int faults});

Event readEvent(Row cost) => (
  ns: cost['ns'] as int,
  rss: cost['rss'] as int,
  user: cost['user_us'] as int,
  sys: cost['system_us'] as int,
  faults: cost['minor_faults'] as int,
);

Event readArm(Row a, int n) => (
  ns: a['nanoseconds'][n] as int,
  rss: a['rssBytes'][n] as int,
  user: a['userMicros'][n] as int,
  sys: a['systemMicros'][n] as int,
  faults: a['minorFaults'][n] as int,
);

int average(Iterable<int> values) =>
    (values.reduce((a, b) => a + b) / values.length).round();

Event batched(Iterable<Event> group) => (
  ns: average(group.map((r) => r.ns)),
  rss: group.map((r) => r.rss).reduce(max),
  user: average(group.map((r) => r.user)),
  sys: average(group.map((r) => r.sys)),
  faults: average(group.map((r) => r.faults)),
);

class Series(
  final String arm,
  final List<Event> events,
  final int? text,
  final int? size,
) {
  late final center = median(events.map((r) => r.ns));
  late final width = spread(events.map((r) => r.ns));
  late final rss = events.map((r) => r.rss).reduce(max);
  List<Object?> get terse => [center, width, rss, text, size];
  Series first(int n) => Series(arm, events.take(n).toList(), text, size);
  Series withMore(Series extra) {
    require(extra.arm == arm && extra.text == text && extra.size == size, arm);
    return Series(arm, [...events, ...extra.events], text, size);
  }

  Series batches(int count) => Series(
    arm,
    [
      for (int i = 0; i < events.length; i += count)
        batched(events.getRange(i, i + count)),
    ],
    text,
    size,
  );
  List<Object?> detail(int work) => [
    arm,
    events.length,
    ...terse,
    median(events.map((r) => r.user)),
    median(events.map((r) => r.sys)),
    median(events.map((r) => r.user + r.sys)),
    median(events.map((r) => r.faults)),
    (work * 1e9 / center).toStringAsFixed(3),
  ];
}

typedef Stats = ({num cost, num band, String verdict});
Stats classify(Series b, Series a, Series aa) {
  final noise =
      (b.center - aa.center).abs() + 2 * max(max(b.width, a.width), aa.width);
  final delta = a.center - b.center;
  return (
    cost: 100 * delta / b.center,
    band: 100 * noise / b.center,
    verdict: delta > noise
        ? 'slower'
        : delta < -noise
        ? 'faster'
        : 'inconclusive',
  );
}

const keys = ['host', 'suite', 'case', 'sample', 'work'];
const measures = ['median_ns', 'spread_ns', 'peak_B', 'text_B', 'file_B'];
List<String> columns(String arm) => [for (final key in measures) '${arm}_$key'];
final allRows = Csv('details', [
  ...keys,
  'arm',
  'runs',
  ...measures,
  'user_us',
  'sys_us',
  'cpu_us',
  'minor_faults',
  'per_s',
]);
final timing = Csv('native', [
  ...keys,
  'runs',
  'change_pct',
  'noise_pct',
  'vs_C',
  'observed_helpers',
  for (final arm in ['C', 'dartc', 'asm', 'control']) ...columns(arm),
]);
final sched = Csv('schedule', [
  ...keys,
  'runs',
  'change_pct',
  'noise_pct',
  'vs_serial',
  for (final arm in ['serial', 'enabled', 'control']) ...columns(arm),
]);
final sdk = Csv('sdk', [
  ...keys,
  'arm',
  'runs',
  ...measures,
  'user_us',
  'sys_us',
  'cpu_us',
  'minor_faults',
  'per_s',
]);

final observedHelpers = <String, String>{};

typedef Observation = ({String part, String verdict, List<Object?> fields});
final comparisons = <(String, String, String), List<Observation>>{};

void comparison(
  Sample host,
  String name,
  String part,
  int work,
  List<Series> arms,
  Stats delta,
) {
  final [c, dart, asm, aa] = arms;
  final id = (host.host, host.suite, name);
  final group = comparisons[id] ??= [];
  require(!group.any((r) => r.part == part), id);
  final helpers = observedHelpers[name];
  group.add((
    part: part,
    verdict: delta.verdict,
    fields: [
      host.host,
      host.suite,
      name,
      part,
      work,
      dart.events.length,
      helpers,
      helpers == 'unmatched' ? 'unmatched' : delta.verdict,
      delta.cost.toStringAsFixed(3),
      delta.band.toStringAsFixed(3),
      dart.center,
      c.center,
      asm.center,
      aa.center,
      (100 * (dart.center - asm.center) / asm.center).toStringAsFixed(3),
      dart.text! - c.text!,
      dart.text! - asm.text!,
      dart.size! - c.size!,
      dart.size! - asm.size!,
      dart.rss - c.rss,
      dart.rss - asm.rss,
    ],
  ));
}

void decisions() {
  final csv = Csv('decisions', [
    ...keys,
    'runs',
    'observed_helpers',
    'vs_C',
    'change_pct',
    'noise_pct',
    'dartc_ns',
    'C_ns',
    'asm_ns',
    'control_ns',
    'vs_asm_pct',
    'text_minus_C_B',
    'text_minus_asm_B',
    'file_minus_C_B',
    'file_minus_asm_B',
    'RSS_minus_C_B',
    'RSS_minus_asm_B',
    'other_slower_views',
  ]);
  for (final group in comparisons.values) {
    final last = group.last;
    require({'short', 'initial', 'all'}.contains(last.part), last.part);
    final prior = group
        .take(group.length - 1)
        .where((r) => r.verdict == 'slower')
        .map((r) => r.part);
    csv.add([...last.fields, prior.join(' ')]);
  }
  csv.save();
}

void write(
  Sample host,
  String name,
  String sample,
  int work,
  List<Series> arms, {
  bool include = true,
  bool application = false,
}) {
  final prefix = [host.host, host.suite, name, sample, work];
  require(
    arms.every(
      (s) => s.events.length == arms.first.events.length && s.center > 0,
    ),
    prefix,
  );
  for (final arm in arms) {
    final row = [...prefix, ...arm.detail(work)];
    allRows.add(row);
    if (application && include) sdk.add(row);
  }
  if (!include || application) return;
  final verdict = classify(arms[0], arms[1], arms.last);
  if (arms.length == 4) comparison(host, name, sample, work, arms, verdict);
  final table = arms.length == 4 ? timing : sched;
  table.add([
    ...prefix,
    arms.first.events.length,
    verdict.cost.toStringAsFixed(3),
    verdict.band.toStringAsFixed(3),
    verdict.verdict,
    if (arms.length == 4) observedHelpers[name],
    for (final a in arms) ...a.terse,
  ]);
}

List<Series> series(Row row) {
  final arms = (row['arms'] as List).cast<Row>();
  final order = row['order'] as List;
  for (final (n, indices) in order.indexed) {
    final strict = row['kind'] == 'compiler' && arms.length == 4;
    final count = strict ? 3 : arms.length;
    final forward = List.generate(count, (i) => (n ~/ 2 + i) % count);
    final expected = n.isEven ? forward : forward.reversed.toList();
    if (strict) expected.insert(const [0, 3, 2, 1][n % 4], 3);
    require(indices.join(',') == expected.join(','), '$n $indices $expected');
  }
  for (final arm in arms) {
    for (final key in [
      'nanoseconds',
      'rssBytes',
      'userMicros',
      'systemMicros',
      'minorFaults',
    ]) {
      require((arm[key] as List).length == order.length, key);
    }
  }
  return [
    for (final arm in arms)
      Series(
        arm['name'],
        [for (int i = 0; i < order.length; i++) readArm(arm, i)],
        arm['textBytes'],
        arm['fileBytes'],
      ),
  ];
}
