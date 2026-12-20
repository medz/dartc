import 'dart:math';

import 'package:crypto/crypto.dart';

import 'applications.dart' show validateFresh;
import 'common.dart';
import 'metrics.dart';

final extra = Csv('variants', [
  'host',
  'case',
  'backend',
  'argv',
  'source_sha256',
  'answer_sha256',
  'flags',
  'fresh_sha256',
  'fresh_text_B',
  'fresh_file_B',
  'warm_text_B',
  'warm_file_B',
]);
final threshold = Csv('threshold', [
  'host',
  'case',
  'owner',
  'policy',
  'first',
  'second',
  'joined',
  'overlap_lower_bound_ns',
  'import',
  'text_sha256',
]);

void sweep(Sample host) {
  final log = host.text('crossover.log');
  final observations = RegExp(
    r'^Thread observations ([\w,-]+) ([\w,]+) (serial|joined)$',
    multiLine: true,
  ).allMatches(log).toList();
  require(observations.length == 54, host.path);
  final rows = host.rows('crossover');
  for (final (i, obs) in observations.indexed) {
    final ref = rows[(i ~/ 3) * 2 + (i % 3 == 2 ? 1 : 0)];
    final id = ref['program'] as String;
    final [kind, left, right, ...] = id.split('-');
    final first = int.parse(left), second = int.parse(right);
    final label = i % 3 == 0 ? 'serial' : id;
    final policy = ['0', 'auto', '1,none'][i % 3];
    final backend = kind == 'mixed' ? 'mixed' : 'ssa';
    require(
      obs[1] == label && obs[2] == policy && ref['work'] == first + second,
      [label, obs[1]],
    );
    final before = log.substring(
      i == 0 ? 0 : observations[i - 1].end,
      obs.start,
    );
    require(
      before.contains('build/dartc backend=$backend target=${host.host}'),
      label,
    );
    final matched = RegExp(
      r'^Verified [\w,-]+ SSA \[together, mix\], imported observe, text sha256=(\w+)$',
      multiLine: true,
    ).allMatches(before).singleOrNull;
    require((matched != null) == (kind == 'mixed'), label);
    final after = log.substring(
      obs.end,
      i + 1 == observations.length ? log.length : observations[i + 1].start,
    );
    final intervals = RegExp(
      r'^joined (\d+) (\d+) (\d+) overlap=(true|false)$',
      multiLine: true,
    ).allMatches(after);
    int lower = 0;
    for (final line in intervals) {
      final diff =
          int.parse(line[1]!) + int.parse(line[2]!) - int.parse(line[3]!);
      require(line[4] == '${diff > 0}', line[0]!);
      lower = max(lower, diff);
    }
    require((obs[3] == 'joined') == intervals.isNotEmpty, label);
    if (policy == '0') require(intervals.isEmpty, label);
    if (policy == '1,none' && first >= 524288) {
      require(intervals.isNotEmpty, label);
    }
    threshold.add([
      host.host,
      '$kind-$left-$right-$policy',
      backend,
      policy,
      first,
      second,
      intervals.length,
      lower,
      if (matched == null) null else 'observe',
      matched?[1],
    ]);
  }
}

List<Series> warmed(Sample sample, Row meta, Row run) {
  final id = meta['program'] as String;
  final strict = id.contains('-strict-');
  require(
    meta['target'] == sample.host &&
        run['target'] == sample.host &&
        meta['expectedSha256'] == run['stdoutSha256'],
    id,
  );
  final builds = series(meta), programs = series(run);
  final arms = builds.map((b) => b.arm).join('/');
  const names = 'dartc/SDK/control';
  require(
    arms == (strict ? '$names/before' : names) &&
        builds.first.events.length == 12,
    id,
  );
  require(
    programs.map((b) => b.arm).join('/') == names &&
        programs.first.events.length == 16,
    id,
  );
  for (final (i, p) in programs.indexed) {
    require(p.size == builds[i].size && p.text == builds[i].text, id);
  }
  write(sample, id, 'warm', 1, builds, application: true);
  write(sample, id, 'run', run['work'], programs, application: true);
  return programs;
}

Series isolated(String arm, List<Row> rows, Row source, String owner) {
  final runs = rows.where((r) => r['arm'] == arm).toList();
  require(runs.length == 11, source['name']);
  final first = runs.first['image'] as Row;
  final files = <String>{};
  final observations = <Event>[];
  for (final r in runs) {
    final compile = r['compile'] as List;
    final output = r['run'] as Row;
    require(
      files.add(compile.last) &&
          r['code'] == 0 &&
          output['code'] == 0 &&
          output['stdout'] == source['stdout'] &&
          output['stderr'] == sha256.convert([]).toString(),
      r['name'],
    );
    if (arm == 'SDK') {
      require(compile.sublist(1, 3).join(' ') == 'compile exe', compile);
    } else {
      require(
        compile.sublist(2, compile.length - 2).join(' ') ==
            source['flags'].join(' '),
        compile,
      );
      require(
        r['image']['sha256'] == first['sha256'] &&
            r['stdout'].startsWith('backend=$owner target='),
        r['name'],
      );
    }
    observations.add(readEvent(r['cost']));
  }
  return Series(arm, observations, first['text'], first['size']);
}

void compare(
  Sample host,
  Row source,
  List<Row> runs,
  Row baseline,
  Series app,
) {
  final name = source['name'] as String;
  require(
    source['source'] == baseline['sourceSha256'] &&
        source['stdout'] == baseline['expectedSha256'] &&
        source['flags'].join(' ') == baseline['options'].join(' '),
    [name, source, baseline['sourceSha256']],
  );
  final owner =
      name.contains('-default-') &&
          {'state', 'collect', 'workers'}.contains(name.split('-').first)
      ? 'mixed'
      : 'ssa';
  validateFresh(name, runs);
  final clean = [
    for (final id in ['dartc', 'SDK', 'control'])
      isolated(id, runs, source, owner),
  ];
  final first = runs.first['image'];
  require(
    first['sha256'] ==
        runs.firstWhere((r) => r['arm'] == 'control')['image']['sha256'],
    name,
  );
  write(host, name, 'clean', 1, clean, application: true);
  extra.add([
    host.host,
    name,
    owner,
    source['argv'].join(' '),
    source['source'],
    source['stdout'],
    source['flags'].join(' '),
    first['sha256'],
    first['text'],
    first['size'],
    app.text,
    app.size,
  ]);
}

void secondary({bool complete = false, Reader read = hosts}) {
  for (final sample in read('latency', complete: complete)) {
    sweep(sample);
    final warm = sample.rows('sdk');
    final builds = warm.where((e) => e['kind'] == 'compiler').toList();
    require(builds.length == 14 && warm.length == 28, sample.path);
    final fresh = read(
      'crossing',
      complete: complete,
    ).where((e) => e.host == sample.host).singleOrNull;
    final inputs = fresh?.rows('inputs');
    final runs = fresh?.rows('fresh');
    for (final b in builds) {
      final name = b['program'];
      final app = warm.singleWhere(
        (e) => e['kind'] == 'sdk' && e['program'] == name,
      );
      final images = warmed(sample, b, app);
      if (fresh == null) continue;
      final source = inputs!.singleWhere((e) => e['name'] == name);
      final rows = runs!.where((e) => e['name'] == name).toList();
      require(rows.length == 33, name);
      compare(fresh, source, rows, b, images.first);
    }
  }
  extra.save();
  threshold.save();
}
