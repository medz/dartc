import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../proof/bind.dart' show dump, section;
import 'common.dart';
import 'seven.dart' show producer, arms;

final table = Csv('sums', [
  'host',
  'activity',
  'case',
  'arm',
  'units',
  'stdout',
  'sha256',
  'file_B',
  'text_B',
  'loader_library_sha256',
  'launcher_object_sha256',
  'launch_ns',
  'peak_B',
]);

void checkBody(String tool, Sample s, String name, Row r, List<Row> rows) {
  final mac = s.host == 'macos-arm64';
  final file = r['file'] as String;
  final path = s.local(file);
  if (r['arm'] == 'dartc') {
    final pair = rows.singleWhere((x) => x['named'] == '$file-symbols');
    final data = pair['textDigest'];
    for (final input in [path, '$path-symbols']) {
      require(
        sha256.convert(section(dump(tool, '-s', input, mac))).toString() ==
            data,
        input,
      );
    }
    final base = '${s.path}/$name/default';
    require(digest(base) == r['sha256'], base);
    for (final option in ['default', 'strict']) {
      final build = rows.singleWhere(
        (x) =>
            x['command'] is List &&
            x['command'].last ==
                '${file.substring(0, file.lastIndexOf("/"))}/$option',
      );
      final flags = build['command'] as List;
      require(
        flags.first == 'build/dartc' &&
            flags.contains('--report-backend') &&
            flags.contains('--only-ssa') == (option == 'strict') &&
            build['stdout'] == 'backend=ssa target=${s.host}\n',
        name,
      );
    }
    return;
  }
  final commands = rows.where((r) => r['command'] is List);
  final guard = commands.singleWhere(
    (r) => r['command'].first == file && r['command'].last == 'bounds',
  );
  final build =
      commands.singleWhere((r) => r['command'].last == file)['command'] as List;
  final listing = dump(tool, '-dr', path, mac);
  final header = RegExp(
    r'^[0-9a-f]+ <_?build_and_sum>:',
    multiLine: true,
  ).allMatches(listing).single;
  final body = listing
      .substring(header.end)
      .split(
        RegExp(
          r'^[0-9a-f]+ <(?!Lmake>|Lread>|Lempty>|Lfull>)',
          multiLine: true,
        ),
      )
      .first;
  final x64 = s.host == 'linux-x64';
  final compare = x64 ? RegExp(r'\bcmpq?\b') : RegExp(r'\bcmp\b');
  final access = x64
      ? RegExp(r'\bmovq?\s+(?:0x)?10\(%\w+\),\s*%')
      : RegExp(r'\b(ldp|ldr)\b');
  final store = x64
      ? RegExp(r'\bmovq?\s+%\w+,\s*(?:0x)?10\(%')
      : RegExp(r'\b(stp|str)\b');
  require(
    guard['exit'] == 0 &&
        build.contains('-DPREFLIGHT') == (s.suite == 'range') &&
        build.contains('-O2') &&
        build.contains('-fwrapv') &&
        compare.hasMatch(body) &&
        access.hasMatch(body) &&
        store.hasMatch(body),
    [name, r['arm']],
  );
}

String loadedDigest(Sample host, List<Row> rows, Row image, String caller) {
  final lib = rows.singleWhere(
    (r) => r['seven'] == 'shared' && r['arm'] == image['arm'],
  );
  final hash = digest(host.local(lib['file']));
  require(
    lib['sha256'] == hash &&
        image['library'] == lib['file'] &&
        image['caller'] == caller,
    [host.host, image['file']],
  );
  return hash;
}

void checkCost(String tool, Sample s, List<Row> rows, Row cost) {
  final name = cost['program'] as String;
  final [kind, size, timer] = name.split('-');
  final hot = timer == 'hot';
  final loader = kind == 'load';
  final rounds = size == 'long' ? (kind == 'sums' ? 16 : 20) : 1;
  final units = loader ? 3 : 2000 * rounds;
  final value = kind == 'sums' ? 1333333000 : 1001000000;
  final output = loader
      ? (hot ? '1\n5 1333333000\n0\n' : '5 1333333000\n')
      : '${hot ? "1\n" : ""}${rounds * value}\n';
  final run = rows.singleWhere((r) => r['case'] == name);
  require(
    cost['stdoutSha256'] == sha256.convert(utf8.encode(output)).toString() &&
        cost['work'] == units &&
        run['work'] == units &&
        run['expected'] == output &&
        run['timer'].endsWith(hot ? '/build/hot-clock' : '/build/clock'),
    name,
  );
  final caller = digest(
    loader ? '${s.path}/load.o' : '${s.path}/$name/caller.o',
  );
  for (final arm in arms) {
    final image = rows.singleWhere(
      (r) => (r['nodes'] ?? r['loads']) == name && r['arm'] == arm,
    );
    final file = image['file'], hash = image['sha256'];
    require(
      digest(s.local(file)) == hash && digest(s.local(run[arm])) == hash,
      name,
    );
    final warm = rows.singleWhere(
      (r) => r['warmup'] == name && r['file'] == file,
    );
    final check = rows.singleWhere((r) => r['execute'] == file);
    require(
      [warm, check].every((r) => r['code'] == 0 && r['stdout'] == output),
      name,
    );
    final loaded = loader ? loadedDigest(s, rows, image, caller) : null;
    if (!loader) checkBody(tool, s, name, image, rows);
    for (final observed in (cost['arms'] as List).cast<Row>().where(
      (a) => a['name'] == arm || arm == 'c' && a['name'] == 'control',
    )) {
      require(
        observed['textBytes'] == image['text'] &&
            observed['fileBytes'] == image['size'],
        name,
      );
    }
    table.add([
      s.host,
      s.suite,
      name,
      arm,
      units,
      output,
      hash,
      image['size'],
      image['text'],
      loaded,
      caller,
      warm['ns'],
      warm['rss'],
    ]);
  }
}

void range(String tool, Sample host, Sample original) {
  final earlier = original.rows('native');
  final rows = host.rows('native');
  final costs = host.rows('range').where((r) => r['kind'] == 'native');
  require(
    costs.length == 8 &&
        rows.where((r) => r['command'] != null).every((r) => r['exit'] == 0),
    host.path,
  );
  for (final prefix in [
    'sums-input',
    'sums-long',
    'lists-input',
    'lists-long',
  ]) {
    for (final phase in ['whole', 'hot']) {
      final name = '$prefix-$phase';
      final cost = costs.singleWhere((r) => r['program'] == name);
      checkCost(tool, host, rows, cost);
      String dartImage(List<Row> data) => data.singleWhere(
        (r) => r['nodes'] == name && r['arm'] == 'dartc',
      )['sha256'];
      require(dartImage(rows) == dartImage(earlier), name);
      final caller = '$name/caller.o';
      require(
        digest('${host.path}/$caller') == digest('${original.path}/$caller'),
        name,
      );
    }
  }
}

void primary(String tool, Sample host, Sample ref) {
  producer(host, ref, host.rows('matrix'), products: ['shared']);
  final rows = host.rows('native');
  final app = host
      .rows('inputs')
      .singleWhere((r) => r['warm'] == 'sums' && r['arm'] == 'dartc');
  final cli = ref
      .rows('matrix')
      .singleWhere(
        (r) => r['case'] == 'mir-strict/sums/exe' && r['stage'] == 'artifact',
      );
  final actual = rows.singleWhere(
    (r) => r['nodes'] == 'sums-input-whole' && r['arm'] == 'dartc',
  );
  require(
    app['sha256'] == cli['sha256'] && actual['sha256'] == cli['sha256'],
    host.path,
  );
  require(
    rows.where((r) => r['command'] != null).every((r) => r['exit'] == 0),
    host.path,
  );
  final costs = host.rows('sums').where((r) => r['kind'] == 'native');
  require(costs.length == 10, host.path);
  for (final prefix in [
    'sums-input',
    'sums-long',
    'lists-input',
    'lists-long',
    'load-three',
  ]) {
    for (final phase in ['whole', 'hot']) {
      checkCost(
        tool,
        host,
        rows,
        costs.singleWhere((r) => r['program'] == '$prefix-$phase'),
      );
    }
  }
}

void main(List<String> args) {
  final baselines = hosts('matrix', complete: true).toList();
  final original = hosts('sums', complete: true).toList();
  for (final host in original) {
    primary(
      args.single,
      host,
      baselines.singleWhere((s) => s.host == host.host),
    );
  }
  for (final host in hosts('range', complete: true)) {
    range(args.single, host, original.singleWhere((s) => s.host == host.host));
  }
  table.save();
}
