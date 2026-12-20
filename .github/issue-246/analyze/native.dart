import 'dart:convert';
import 'dart:io';

import 'common.dart';
import 'metrics.dart';

const referenceArms = ['c', 'dartc', 'assembly', 'control'];
const files = {
  'abi': ['abi'],
  'seven': ['seven'],
  'sums': ['sums'],
  'range': ['range'],
  'latency': ['latency', 'crossover'],
  'parallel': ['parallel'],
  'budget': ['budget'],
  'programs': ['programs'],
  'crossover': ['crossover'],
  'mixed': ['recheck', 'whole', 'hot', 'startup'],
};
final blocks = StringBuffer();

Map<String, Row> receipts(Sample host, String file) {
  final log = host.text('$file.log');
  final matches = RegExp(r'```dartc-benchmark\s*(\{[\s\S]*?\})\s*```')
      .allMatches(log);
  final seen = <String, Row>{};
  for (final match in matches) {
    final row = jsonDecode(match[1]!) as Row;
    require(
      row['before'] == base &&
          row['after'] == base &&
          row['target'] == host.host,
      row,
    );
    final name = row['program'] as String;
    require(!seen.containsKey(name), name);
    seen[name] = row;
    blocks.writeln('<!-- ${host.suite}/${host.job}/$file.log -->');
    blocks.writeln(match[0]);
  }
  return seen;
}

void references(Sample host, List<Row> rows, String file) {
  final log = receipts(host, file);
  final starts = rows.where((r) => r['kind'] == 'native');
  final followups = {
    for (final r in rows.where((r) => r['kind'] == 'extended')) r['program']: r,
  };
  for (final row in starts) {
    final name = row['program'] as String;
    final work = row['work'] as int;
    final arms = series(row);
    require(
      arms.map((r) => r.arm).join() == referenceArms.join() &&
          arms.every((a) => a.events.length == 16),
      name,
    );
    write(host, name, 'first11', work, arms.map((s) => s.first(11)).toList());
    write(host, name, 'initial', work, arms);
    final extra = followups.remove(name);
    var individual = arms;
    final verdict = classify(arms.first, arms[1], arms.last);
    require((extra != null) == (verdict.verdict == 'inconclusive'), [
      name,
      verdict,
    ]);
    if (extra != null) {
      require(
        extra['stdoutSha256'] == row['stdoutSha256'] && extra['work'] == work,
        name,
      );
      final more = series(extra);
      final count = more.first.events.length ~/ 16;
      require(
        count > 0 && count % 8 == 0 && more.first.events.length == 16 * count,
        count,
      );
      final batches = more.map((s) => s.batches(count)).toList();
      write(host, name, 'batch×$count', work, batches);
      individual = [for (int i = 0; i < 4; i++) arms[i].withMore(more[i])];
      write(host, name, 'all', work, individual);
    }
    final receipt = log.remove(name)!;
    for (final s in individual) {
      final elapsed = receipt['microseconds'][s.arm] as num;
      require((s.center / 1000 - elapsed).abs() < 1e-6, [
        name,
        s.arm,
        elapsed,
        s.center,
      ]);
    }
  }
  require(log.isEmpty && followups.isEmpty, [
    host.path,
    file,
    log.keys,
    followups.keys,
  ]);
}

Row image(Sample sample, List<Row> images, String name, String arm) {
  if (sample.suite == 'abi' || sample.suite == 'latency') {
    final [program, kind, ...] = name.split('-');
    return images.singleWhere((a) => a['linked'] == '$program/$kind/$arm');
  }
  final policy = name.split('-')[2];
  if (arm == 'dartc') {
    return images.singleWhere(
      (a) => a['program'] == 'extended' && a['policy'] == policy,
    );
  }
  return images.singleWhere(
    (a) =>
        a['control'] != null &&
        a['control'].endsWith('/$policy-true-$arm') == true,
  );
}

void short(Sample host, List<Row> rows) {
  if (rows.isEmpty) return;
  final images = host.rows('native');
  final cases = rows.map((r) => r['program'] as String).toSet();
  for (final name in cases) {
    final group = rows.where((e) => e['program'] == name);
    final work = group.first['work'] as int;
    final stdout = group.first['stdout'];
    final arms = <Series>[];
    final count = host.suite == 'latency' ? 88 : 11;
    require(
      group.length == (count + 1) * 4 &&
          group.every(
            (r) => r['stdout'] == stdout && r['exit'] == 0 && work == r['work'],
          ),
      name,
    );
    for (final arm in referenceArms) {
      final meta = image(host, images, name, arm == 'control' ? 'c' : arm);
      final data = group.where((r) => r['arm'] == arm);
      require(
        data.map((e) => e['round']).join(',') ==
            List.generate(count + 1, (i) => i - 1).join(','),
        name,
      );
      arms.add(
        Series(
          arm,
          data.skip(1).map(readEvent).toList(),
          meta['text'],
          meta['size'],
        ),
      );
    }
    if (count > 11) {
      write(host, name, 'first11', work, arms.map((a) => a.first(11)).toList());
    }
    write(host, name, 'short', work, arms);
  }
}

void comparisons(Sample host, String file, List<Row> rows) {
  for (final row in rows) {
    final app = file == 'startup';
    final arms = series(row);
    final name = row['program'] as String;
    require(arms.map((r) => r.arm).join('/') == 'before/after/control', name);
    final n = arms.first.events.length;
    require(
      app
          ? n == 18
          : host.suite == 'latency'
          ? n == 16
          : n == 11 || n == 33,
      n,
    );
    if (app) {
      for (final (i, label) in ['dartc', 'SDK', 'control'].indexed) {
        final a = arms[i];
        arms[i] = Series(label, a.events, a.text, a.size);
      }
    }
    write(
      host,
      name,
      app ? 'app-size' : 'schedule',
      row['work'],
      arms,
      application: app,
    );
  }
}

void helpers(Sample sample) {
  observedHelpers.clear();
  if (!['crossover', 'budget'].contains(sample.suite)) return;
  final obs = <String, List<int>>{};
  for (final row in sample.rows('native')) {
    if (row['observed'] == null && row['budget'] == null) continue;
    final id =
        row['budget'] ??
        'pair-${row["n"]}-${row["policy"]}-${row["hot"] == true ? "1600-hot" : "160-whole"}';
    (obs[id] ??= []).add(row['joins']);
  }
  for (final group in obs.entries) {
    final values = group.value;
    require(values.length == (sample.suite == 'budget' ? 6 : 3), group.key);
    observedHelpers[group.key] = values.toSet().length == 1
        ? '${values.first}'
        : 'unmatched';
  }
}

void collect({bool complete = false, Reader read = hosts}) {
  for (final suite in files.entries) {
    for (final sample in read(suite.key, complete: complete)) {
      helpers(sample);
      for (final name in suite.value) {
        final rows = sample.rows(name);
        require(
          rows.every(
            (r) =>
                r['target'] == sample.host &&
                {
                  'revisions',
                  'extended',
                  'native',
                  'short',
                }.contains(r['kind']),
          ),
          sample.path,
        );
        references(sample, rows, name);
        short(sample, rows.where((r) => r['kind'] == 'short').toList());
        comparisons(
          sample,
          name,
          rows.where((r) => r['kind'] == 'revisions').toList(),
        );
      }
    }
  }
  decisions();
  timing.save();
  sched.save();
  File('${out.path}/receipts.md').writeAsStringSync(blocks.toString());
}

void main() {
  collect();
  sdk.save();
  allRows.save();
}
