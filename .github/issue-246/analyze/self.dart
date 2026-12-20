import 'dart:math' show max;

import 'common.dart';
import 'metrics.dart';
import 'images.dart' show bytes, total, text, retained;

const policies = {
  'serial': '0',
  'auto': 'auto',
  'fixed': '1,none',
  'control': 'copy of 0',
};
final table = Csv('self', [
  'host',
  'phase',
  'compiler',
  'policy',
  'runs',
  'wall_ns',
  'spread_ns',
  'cpu_us',
  'user_us',
  'system_us',
  'peak_B',
  'median_rss_B',
  'minor_faults',
  'text_B',
  'retained_B',
  'image_B',
  'compiler_sha256',
  'output_sha256',
  'vs_serial_pct',
  'noise_pct',
  'verdict',
  'joins',
  'worker_ns',
  'max_overlap_lower_bound_ns',
]);
final observed = Csv('builds', [
  'host',
  'phase',
  'arm',
  'index',
  'ns',
  'rss_B',
  'user_us',
  'sys_us',
  'minor_faults',
  'load1',
  'output_B',
  'output_sha256',
]);
Series read(Sample host, List<Row> data, Row image, String name, String kind) {
  final rows = data
      .where((e) => e['kind'] == kind && e['arm'] == name)
      .toList();
  require(
    rows.length == 12 &&
        rows.asMap().entries.every((x) => x.key == x.value['index']),
    [name, kind],
  );
  final section = bytes(host, image);
  for (final r in rows) {
    observed.add([
      host.host,
      kind,
      name,
      r['index'],
      r['ns'],
      r['rss'],
      r['user_us'],
      r['system_us'],
      r['minor_faults'],
      r['load'][0],
      r['size'],
      r['sha256'],
    ]);
  }
  return Series(
    name,
    rows.skip(1).map(readEvent).toList(),
    total(section, text),
    image['size'],
  );
}

void phase(
  Sample sample,
  List<Row> rows,
  Map<String, Row> images,
  String kind,
) {
  final arms = [
    for (final name in policies.keys)
      read(sample, rows, images[name]!, name, kind),
  ];
  int round = 0;
  final measured = rows.where((e) => e['kind'] == kind).toList();
  for (int n = 0; n < 12; n++) {
    final order = List.generate(
      4,
      (i) => policies.keys.elementAt((n ~/ 2 + i) % 4),
    );
    for (final arm in n.isEven ? order : order.reversed) {
      final r = measured[round++];
      require(
        r['arm'] == arm && r['index'] == n && r['command'][1] == 'build/$arm',
        r['command'],
      );
    }
  }
  for (final a in arms) {
    final image = images[a.arm]!;
    final launch = kind == 'startup';
    final comparisons = classify(arms.first, a, arms.last);
    final probes = rows
        .where((r) => r['kind'] == 'probe' && r['arm'] == a.arm)
        .singleOrNull;
    final joins = RegExp(
      r'^joined (\d+) (\d+) (\d+)$',
      multiLine: true,
    ).allMatches(probes?['stderr'] ?? '');
    var cpu = 0, overlap = 0;
    for (final join in joins) {
      final [caller, worker, wall] = [
        for (int i = 1; i <= 3; i++) int.parse(join[i]!),
      ];
      cpu += worker;
      overlap = max(overlap, caller + worker - wall);
    }
    if (a.arm == 'fixed') require(joins.isNotEmpty, sample.path);
    final probe = !launch && probes != null;
    final events = a.events;
    final other = a.arm != 'serial';
    table.add([
      sample.host,
      kind,
      a.arm,
      policies[a.arm],
      events.length,
      a.center,
      a.width,
      median(events.map((r) => r.user + r.sys)),
      median(events.map((r) => r.user)),
      median(events.map((r) => r.sys)),
      a.rss,
      median(events.map((r) => r.rss)),
      median(events.map((r) => r.faults)),
      a.text,
      total(bytes(sample, image), retained),
      a.size,
      image['sha256'],
      launch ? null : images['auto']!['sha256'],
      other ? comparisons.cost.toStringAsFixed(4) : null,
      other ? comparisons.band.toStringAsFixed(4) : null,
      other ? comparisons.verdict : null,
      probe ? joins.length : null,
      probe ? cpu : null,
      probe ? overlap : null,
    ]);
  }
}

void verify(Sample sample) {
  final rows = sample.rows('builds');
  final log = sample.text('self.log');
  final current = RegExp(
    r'^([a-f0-9]{64})  build/current$',
    multiLine: true,
  ).firstMatch(log)![1]!;
  require(
    sample.text('prepare.log').contains('$current  build/dartc\n') &&
        log.contains('$current  build/dartc\n') &&
        log.contains('No generated worker symbol in serial compiler'),
    sample.path,
  );
  final refused = rows.singleWhere((r) => r['kind'] == 'strict');
  require(
    refused['code'] == 1 &&
        refused['sha256'] == null &&
        refused['stderr'].contains('Not supported yet:'),
    refused,
  );
  final images = <String, Row>{};
  for (final r in rows.where((e) => e['kind'] == 'prepare')) {
    final name = r['arm'] as String;
    require(
      r['command'].contains('--parallel=${policies[name]}'),
      r['command'],
    );
    images[name] = {...r, 'sections': sample.text('$name.sections')};
  }
  images['control'] = images['serial']!;
  require(images.length == 4, images.keys);
  final answers = rows
      .where((r) => r['kind'] == 'startup')
      .map((r) => r['stdout'])
      .toSet();
  require(
    answers.length == 1 && answers.single.contains('--parallel'),
    sample.path,
  );
  for (final r in rows.where((e) => e['kind'] != 'strict')) {
    require(r['code'] == 0 && r['ns'] > 0 && r['rss'] > 0, sample.host);
    if (r['kind'] == 'startup') continue;
    require(
      r['stdout'].startsWith('backend=mixed target=${sample.host}\n') &&
          r['command'][2] == refused['command'][2],
      r['command'],
    );
    if (r['kind'] == 'prepare') continue;
    require(
      r['command'].contains('--parallel=auto') &&
          r['sha256'] == images['auto']!['sha256'] &&
          r['size'] == images['auto']!['size'],
      [r['kind'], r['arm'], r['index']],
    );
  }
  for (final kind in ['startup', 'self']) {
    phase(sample, rows, images, kind);
  }
}

void compiler({bool complete = false, Reader read = hosts}) {
  for (final sample in read('self', complete: complete)) {
    verify(sample);
  }
  table.save();
  observed.save();
}

void main(List<String> args) {
  compiler(complete: args.contains('complete'));
}
