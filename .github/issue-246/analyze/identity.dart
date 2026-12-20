import 'dart:convert';
import 'dart:io';

import 'common.dart';
import 'mixed.dart' show required;

late final Csv table;
late final Csv apps;
late final Row catalog;
late String revision;
late String attempt;

Sample activity(String host, String suite) =>
    hosts(suite, complete: true).singleWhere((a) => a.host == host);

Sample verify(MapEntry<String, String> host, String group) {
  final name = '$group-${host.key}-$attempt';
  final directory = '$root/raw/$group/$name';
  final path = group == 'relink' ? '$directory/setup' : directory;
  final artifact = (catalog['artifacts'] as List).cast<Row>().singleWhere(
    (e) => e['name'] == name,
  );
  require(artifact['digest'] == 'sha256:${digest("$directory.zip")}', name);
  final sample = Sample(host.value, path, group, artifact['id']);
  require(sample.text('revision').trim() == revision, name);
  for (final line
      in sample.text('changes.txt').split('\n').where((e) => e.isNotEmpty)) {
    final file = line.split('\t').last;
    require(
      file == 'bench/README.md' || file.startsWith('bench/native/baseline/'),
      line,
    );
  }
  final reference = activity(host.value, 'matrix');
  final boot = sample.text('prepare.log');
  final match = RegExp(r'^([a-f0-9]{64})  build/dartc$', multiLine: true);
  final binary = match.allMatches(boot).single[1];
  require(
    binary == match.allMatches(reference.text('prepare.log')).single[1],
    name,
  );
  require(
    boot.contains(revision) &&
        digest('$path/pubspec.lock') ==
            digest('${reference.path}/pubspec.lock'),
    name,
  );
  record(sample, 'compiler', 'build/dartc', binary, binary, 'identical');
  return Sample(sample.host, directory, group, sample.job);
}

void record(
  Sample sample,
  String suite,
  String key,
  String? a,
  String? b,
  String note,
) {
  table.add([sample.host, revision, sample.job, suite, key, a, b, note]);
}

void matrix(Sample sample) {
  final src = activity(sample.host, 'matrix');
  final records = src.rows('matrix');
  final rerun = sample.rows('matrix');
  require(
    records.length == rerun.length &&
        src.text('owners.log') == sample.text('owners.log'),
    sample.host,
  );
  int images = 0;
  for (final (i, r) in rerun.indexed) {
    final ref = records[i];
    for (final field in [
      'case',
      'stage',
      'code',
      'sha256',
      'size',
      'text',
      'stdout',
      'stderr',
    ]) {
      if (field == 'stdout' && r['stage'] == 'symbols') continue;
      require(ref[field] == r[field], [
        sample.host,
        r['case'],
        r['stage'],
        field,
      ]);
    }
    if (r['sha256'] == null) continue;
    final hash = digest(sample.local(r['file']));
    require(hash == r['sha256'], r['file']);
    final id = (r['file'] as String).split('/matrix/').last;
    record(sample, 'matrix', id, ref['sha256'], hash, 'identical');
    images++;
  }
  require(images == 152, sample.host);
}

String difference(List<int> a, List<int> b, String key) {
  require(a.length == b.length, key);
  if (key.endsWith('.a')) {
    int pos = 8;
    final dates = <int>{};
    while (pos < a.length) {
      dates.addAll(List.generate(12, (i) => pos + 16 + i));
      final count = int.parse(
        ascii.decode(a.sublist(pos + 48, pos + 58)).trim(),
      );
      pos += 60 + count + count % 2;
    }
    require(pos == a.length, key);
    for (int i = 0; i < a.length; i++) {
      require(a[i] == b[i] || dates.contains(i), [key, i]);
    }
    return 'ar member timestamp only';
  }
  final pattern = RegExp(r'-[0-9a-f]{6}\.o\x00');
  final first = latin1.decode(a), second = latin1.decode(b);
  require(first.replaceAll(pattern, '') == second.replaceAll(pattern, ''), key);
  final names = pattern.allMatches(first);
  require(
    names.isNotEmpty && names.length == pattern.allMatches(second).length,
    key,
  );
  return 'temporary .o suffix only';
}

void images(Sample host, String kind) {
  final src = activity(host.host, kind == 'recheck' ? 'mixed' : kind);
  final baseline = src
      .rows('native')
      .where((x) => x['sha256'] != null)
      .toList();
  final rows = host.rows('$kind.images').where((x) => x['sha256'] != null);
  const counts = {
    'recheck': 12,
    'programs': 48,
    'abi': 54,
    'parallel': 30,
    'crossover': 18,
  };
  require(rows.length == counts[kind], kind);
  final seen = <String>{};
  for (final sample in rows) {
    final path = sample['file'] as String;
    final key = path.split('/fixed/').last;
    require(seen.add(key), key);
    final ref = baseline.singleWhere((e) => e['file'] == path);
    String note = 'identical';
    require(
      sample['text'] == ref['text'] && sample['size'] == ref['size'],
      key,
    );
    if (path.contains('/build/results/')) {
      require(
        digest(host.local(path)) == sample['sha256'] &&
            digest(src.local(path)) == ref['sha256'],
        key,
      );
    }
    if (sample['sha256'] != ref['sha256']) {
      require(
        sample['control'] != null ||
            sample['library'] != null && !key.contains('/dartc/'),
        key,
      );
      note = difference(
        File(src.local(path)).readAsBytesSync(),
        File(host.local(path)).readAsBytesSync(),
        key,
      );
    }
    record(host, kind, key, ref['sha256'], sample['sha256'], note);
  }
}

void services(Sample host, Row row) {
  final name = row['mixed'];
  final native = row['artifacts']['native'] as Row;
  final api = row['artifacts']['api'] as Row;
  final command = row['artifacts']['command'] as Row;
  require(
    api['sha256'] == command['sha256'] &&
        api['text_sha256'] == native['text_sha256'],
    name,
  );
  for (final e in [native, api, command]) {
    require(
      digest(host.local(e['file'])) == e['sha256'] &&
          e['exit'] == 0 &&
          e['stdout'] == native['stdout'] &&
          e['stderr'] == native['stderr'],
      name,
    );
  }
  final left = File(host.local(native['file'])).readAsBytesSync();
  final right = File(host.local(api['file'])).readAsBytesSync();
  require(left.length == right.length, name);
  final changes = [
    for (var i = 0; i < left.length; i++)
      if (left[i] != right[i]) i,
  ];
  require(changes.isEmpty == row['sameFile'], name);
  apps.add([
    host.host,
    name,
    (row['required'] as List).join(' '),
    native['sha256'],
    api['sha256'],
    native['text_sha256'],
    native['size'],
    changes.length,
    changes.join(' '),
    native['stdout'],
  ]);
}

void applications(Sample host) {
  final measured = activity(host.host, 'applications').rows('inputs');
  final apps = host.rows('fresh');
  final cases = host.rows('inputs');
  require(apps.length == 18 && cases.length == 11, host.host);
  for (final row in cases) {
    if (row['mixed'] != null) {
      services(host, row);
      continue;
    }
    final name = row['name'];
    final input = measured.singleWhere((r) => r['name'] == name);
    final binary = measured.singleWhere(
      (r) => r['warm'] == name && r['arm'] == 'dartc',
    );
    for (final k in ['source', 'stdout', 'input']) {
      require(row[k] == input[k], name);
    }
    final hash = digest('${host.path}/$name');
    require(hash == binary['sha256'], name);
    record(host, 'applications', name, binary['sha256'], hash, 'identical');
    for (final run in apps.where((r) => r['name'] == name)) {
      if (run['code'] == 0) {
        require(
          run['image']['sha256'] == hash &&
              run['run']['stdout'] == input['stdout'],
          name,
        );
      } else {
        require(
          run['arm'] == 'strict' &&
              run['code'] == 1 &&
              ['dart_style', 'markdown'].contains(name),
          name,
        );
      }
    }
  }
}

void initialize(String group, String n, String commit) {
  catalog = jsonDecode(File('$root/$group.json').readAsStringSync()) as Row;
  revision = commit;
  attempt = n;
  table = Csv('$group-$n', [
    'host',
    'revision',
    'artifact',
    'suite',
    'case',
    'baseline',
    'rebuilt',
    'agreement',
  ]);
}

void main(List<String> args) {
  final [tool, n, commit] = args;
  initialize('identity', n, commit);
  apps = Csv('services-$n', [
    'host',
    'app',
    'required',
    'cli_sha256',
    'api_jit_sha256',
    'text_sha256',
    'file_B',
    'different_B',
    'offsets_zero_based',
    'stdout_sha256',
  ]);
  for (final label in labels.entries) {
    final sample = verify(label, 'identity');
    matrix(sample);
    applications(sample);
    for (final kind in [
      'abi',
      'programs',
      'parallel',
      'crossover',
      'recheck',
    ]) {
      images(sample, kind);
    }
    final earlier = required(activity(sample.host, 'mixed'), tool);
    for (final e in required(sample, tool).entries) {
      require(e.value == earlier[e.key], e.key);
      record(
        sample,
        'mixed',
        e.key,
        earlier[e.key]!.image,
        e.value.image,
        'identical',
      );
    }
    print('${sample.host} ${sample.job}');
  }
  table.save();
  apps.save();
}
