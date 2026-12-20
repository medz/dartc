import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../proof/bind.dart' show dump;
import 'common.dart';
import 'matrix.dart' show owners;
import 'selection.dart' as selection;
import 'wrappers.dart' show bodies;

const kinds = ['object', 'static', 'shared'];
const arms = ['c', 'dartc', 'assembly'];
const chain = 4000003;
const original = '5 1 -2147483648 1333333000 10201\n';
const answers = {
  'caller': original,
  'direct': '1\n-9223372036842775807\n',
  'record': '1\n-9223372036842775807\n',
  'step': '1\n12000003\n',
  'called': '1\n12000003\n',
  'narrow': '1\n-2135483647\n',
  'lists': '1\n10666745608\n',
};

final table = Csv('seven', [
  'host',
  'kind',
  'arm',
  'artifact_sha256',
  'library_B',
  'text_B',
  'caller_object_sha256',
  'caller_sha256',
  'repeat_object_sha256',
  'repeat_sha256',
  'object_locks',
  'object_unlocks',
  'object_allocations',
  'object_frees',
]);

void producer(
  Sample host,
  Sample reference,
  List<Row> rows, {
  List<String> products = kinds,
}) {
  require(rows.length == 22 * products.length + 2, host.path);
  final old = reference.rows('matrix');
  for (final kind in products) {
    for (final mode in ['default', 'strict']) {
      final id = 'mir-$mode/steps/$kind';
      final group = rows.where((r) => r['case'] == id);
      Iterable<Row> stage(String key) => group.where((r) => r['stage'] == key);
      final gen = stage('generation').single;
      final image = stage('artifact').single;
      final hash = digest(host.local(image['file']));
      final body = old.singleWhere(
        (r) => r['stage'] == 'artifact' && r['case'] == id,
      );
      final files = 'matrix/$id/steps.h';
      final command = gen['command'] as List;
      require(
        gen['stdout'] == 'backend=ssa target=${host.host}\n' &&
            command.contains('--report-backend') &&
            command[1] == 'test/library/steps.dart' &&
            command.contains('--only-ssa') == (mode == 'strict') &&
            !command.contains('--no-simplify-mir') &&
            hash == image['sha256'] &&
            hash == body['sha256'] &&
            owners(reference, id, body) == bodies &&
            digest('${host.path}/$files') == digest('${reference.path}/$files'),
        id,
      );
      require(
        group.every((r) => r['code'] == null || r['code'] == 0) &&
            stage('link').length == 2 &&
            stage('execute').length == 2 &&
            stage('execute')
                .every((r) => r['stdout'] == original && r['stderr'] == '') &&
            stage('load').length == (kind == 'shared' ? 1 : 0) &&
            stage('load').every(
              (r) => r['stdout'] == '5 1333333000\n' && r['stderr'] == '',
            ),
        id,
      );
    }
  }
}

List<int?> relocations(Sample host, String tool, Row image) {
  if (image['seven'] != 'object') return List.filled(4, null);
  final listing = dump(
    tool,
    '-dr',
    host.local(image['file']),
    host.host == 'macos-arm64',
  );
  int calls(String name) => RegExp(name).allMatches(listing).length;
  final enter = calls('pthread_mutex_lock'),
      exit = calls('pthread_mutex_unlock');
  final allocations = calls('malloc'), releases = calls('free');
  final arm = image['arm'];
  require(enter == 7 && exit > 0, [host.host, arm, enter, exit]);
  if (arm != 'dartc') {
    require(allocations > 0 && allocations == releases && calls('abort') > 0, [
      host.host,
      arm,
      allocations,
      releases,
    ]);
  }
  return [enter, exit, allocations, releases];
}

void checkCaller(Sample s, List<Row> rows, Row image, String tool) {
  final kind = image['seven'], arm = image['arm'];
  final name = image['file'];
  require(digest(s.local(name)) == image['sha256'], name);
  final hashes = <String>[];
  for (final label in ['original', 'repeat']) {
    final r = rows.singleWhere(
      (r) => r['caller'] == label && r['kind'] == kind && r['arm'] == arm,
    );
    final object = digest('${s.path}/$kind/$label.o');
    final hash = digest(s.local(r['file']));
    require(r['objectDigest'] == object && r['sha256'] == hash, name);
    hashes.addAll([object, hash]);
    final runs = rows.where((v) => v['execute'] == r['file']);
    final full = label == 'original';
    require(runs.length == (full ? 1 : 6), name);
    for (final pair in answers.entries.where(
      (v) => (v.key == 'caller') == full,
    )) {
      final run = runs.singleWhere(
        (v) => (v['args'] as List).join() == (full ? '' : pair.key),
      );
      require(
        run['code'] == 0 && run['stderr'] == '' && run['stdout'] == pair.value,
        run,
      );
    }
  }
  table.add([
    s.host,
    kind,
    arm,
    image['sha256'],
    image['size'],
    image['text'],
    ...hashes,
    ...relocations(s, tool, image),
  ]);
}

void measure(Sample s, List<Row> rows, Row cost) {
  final name = cost['program'] as String;
  final [_, kind, op, section] = name.split('-');
  final job = rows.singleWhere((r) => r['case'] == name);
  final full = op == 'caller';
  final number = switch (op) {
    'caller' => 1,
    'lists' => 8,
    _ => chain,
  };
  final output = answers[op]!;
  final timer = section == 'hot' ? 'hot-clock' : 'clock';
  require(
    job['work'] == number &&
        cost['work'] == number &&
        job['expected'] == output &&
        (job['args'] as List).join() == (full ? '' : op) &&
        cost['stdoutSha256'] ==
            sha256.convert(utf8.encode(output)).toString() &&
        (job['options'] as List).join(' ') ==
            '--only-ssa --report-backend --kind $kind' &&
        (job['timer'] as String).endsWith('/build/$timer'),
    name,
  );
  for (final sample in (cost['arms'] as List).cast<Row>()) {
    final arm = sample['name'] == 'control' ? 'c' : sample['name'];
    final linked = rows.singleWhere(
      (r) =>
          r['caller'] == (full ? 'original' : 'repeat') &&
          r['kind'] == kind &&
          r['arm'] == arm,
    );
    require(
      sample['fileBytes'] == linked['size'] &&
          sample['textBytes'] == linked['text'] &&
          digest(s.local(job[arm])) == linked['sha256'],
      [name, arm],
    );
  }
}

void main(List<String> args) {
  final reference = hosts('matrix', complete: true).toList();
  for (final host in hosts('seven', complete: true)) {
    final baseline = reference.singleWhere((s) => s.host == host.host);
    producer(host, baseline, host.rows('matrix'));
    selection.inspect(args.single, host, baseline);
    final rows = host.rows('native');
    require(
      rows.where((r) => r['command'] != null).every((r) => r['exit'] == 0),
      host.path,
    );
    for (final kind in kinds) {
      for (final arm in arms) {
        final image = rows.singleWhere(
          (r) => r['seven'] == kind && r['arm'] == arm,
        );
        checkCaller(host, rows, image, args.single);
      }
    }
    final costs = host.rows('seven').where((r) => r['kind'] == 'native');
    final seen = costs.map((r) => r['program']).toSet();
    final expected = {
      for (final kind in kinds)
        for (final op in answers.keys)
          for (final part in ['whole', if (op != 'caller') 'hot'])
            'seven-$kind-$op-$part',
    };
    require(costs.length == 39 && seen.containsAll(expected), host.path);
    for (final r in costs) {
      measure(host, rows, r);
    }
  }
  selection.table.save();
  table.save();
}
