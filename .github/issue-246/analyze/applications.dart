import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'common.dart';
import 'metrics.dart';

final checks = Csv('applications', [
  'host',
  'program',
  'selection',
  'backend',
  'code',
  'source_sha256',
  'input_sha256',
  'expected_sha256',
  'image_sha256',
  'text_B',
  'file_B',
  'warm_image_sha256',
  'warm_file_B',
  'stderr_sha256',
  'observed_symbols',
  'observation',
]);
const names = [
  'hello',
  'dart_style',
  'markdown',
  'kept',
  'lists',
  'record_sum',
  'sieve',
  'sum',
  'trees',
];
const labels = ['dartc', 'SDK', 'control'];

void validateFresh(String name, List<Row> runs) {
  final timed = runs.where((e) => e['arm'] != 'strict').toList();
  final message = timed.first['run']['diagnostic'] as String;
  final signature = sha256.convert(utf8.encode(message)).toString();
  if (name == 'dart_style') {
    require(
      'package:dart_flutter_team_lints/analysis_options.yaml'
              .allMatches(message)
              .length ==
          11,
      name,
    );
  } else {
    require(message.isEmpty, name);
  }
  for (final (i, row) in timed.indexed) {
    final n = i ~/ 3;
    final k = n.isEven ? i % 3 : 2 - i % 3;
    require(
      row['round'] == n &&
          row['arm'] == labels[(n ~/ 2 + k) % 3] &&
          row['stderr'] == '' &&
          row['run']['stderr'] == signature,
      name,
    );
  }
}

Series fresh(
  Sample host,
  String name,
  Row source,
  List<Row> runs,
  String arm,
  Row warm,
) {
  final builds = runs.where((r) => r['arm'] == arm).toList();
  require(builds.length == 11, name);
  final first = builds.first['image'] as Row;
  final backend = arm == 'SDK'
      ? 'SDK'
      : {'dart_style', 'markdown'}.contains(name)
      ? 'mixed'
      : 'ssa';
  final seen = <String>{};
  final events = <Event>[];
  for (final (index, row) in builds.indexed) {
    require(row['code'] == 0 && row['round'] == index, row);
    final run = row['run'] as Row;
    require(run['code'] == 0 && run['stdout'] == source['stdout'], run);
    final command = row['compile'] as List;
    require(
      command.contains(source['entry']) && seen.add(command.last as String),
      command,
    );
    if (arm != 'SDK') {
      require(
        row['stdout'].startsWith('backend=$backend target=${host.host}\n') &&
            row['image']['sha256'] == warm['sha256'],
        row['stdout'],
      );
    } else {
      require(command.contains('compile') && command.contains('exe'), command);
    }
    events.add(readEvent(row['cost']));
  }
  return Series(arm, events, first['text'], first['size']);
}

void evidence(
  Sample host,
  String name,
  Row source,
  List<Row> runs,
  List<Row> warm,
  Row? mixed,
) {
  for (final arm in ['dartc', 'SDK', 'strict']) {
    final row = runs.firstWhere((r) => r['arm'] == arm);
    final report = row['code'] == 0 ? row['stdout'] : row['stderr'];
    final owner = arm == 'SDK'
        ? 'SDK'
        : row['code'] == 1
        ? 'refused'
        : mixed == null
        ? 'ssa'
        : 'mixed';
    final diagnostic = arm == 'SDK' || owner == 'ssa'
        ? ''
        : (report as String)
              .split('\n')
              .where((l) => l.contains('Not supported yet:'))
              .first
              .replaceFirst(RegExp(r'^.*/fixed/'), '');
    final binary = arm == 'strict'
        ? null
        : warm.singleWhere((r) => r['arm'] == arm);
    checks.add([
      host.host,
      name,
      arm,
      owner,
      row['code'],
      source['source'],
      source['input'],
      source['stdout'],
      row['image']?['sha256'],
      row['image']?['text'],
      row['image']?['size'],
      binary?['sha256'],
      binary?['size'],
      row['run']?['stderr'],
      owner == 'mixed' ? (mixed!['required'] as List).join(' ') : '',
      diagnostic,
    ]);
  }
}

void validate(
  Sample host,
  String name,
  List<Row> builds,
  List<Row> inputs,
  List<Row> records,
) {
  final source = inputs.singleWhere((r) => r['name'] == name);
  final runs = builds.where((r) => r['name'] == name).toList();
  require(runs.length == 34, name);
  validateFresh(name, runs);
  final strict = runs.singleWhere((r) => r['arm'] == 'strict');
  final mixed = inputs.where((r) => r['mixed'] == name).singleOrNull;
  final warm = inputs.where((r) => r['warm'] == name).toList();
  final ordinary = warm.singleWhere((e) => e['arm'] == 'dartc');
  if ({'markdown', 'dart_style'}.contains(name)) {
    require(
      strict['code'] == 1 &&
          strict['stderr'].contains('Not supported yet:') &&
          mixed != null &&
          mixed['sha256'] == mixed['namedText'],
      name,
    );
  } else {
    require(
      strict['code'] == 0 &&
          strict['run']['stdout'] == source['stdout'] &&
          strict['image']['sha256'] == ordinary['sha256'],
      name,
    );
  }
  evidence(host, name, source, runs, warm, mixed);
  write(host, name, 'clean', 1, [
    for (final arm in labels)
      fresh(
        host,
        name,
        source,
        runs,
        arm,
        warm.singleWhere((r) => r['arm'] == arm),
      ),
  ], application: true);
  final compiler = records.singleWhere(
    (e) => e['program'] == name && e['kind'] == 'compiler',
  );
  final sdkRun = records.singleWhere(
    (e) => e['program'] == name && e['kind'] == 'sdk',
  );
  final first = series(compiler), second = series(sdkRun);
  require(
    compiler['expectedSha256'] == source['stdout'] &&
        compiler['sourceSha256'] == source['source'] &&
        sdkRun['stdoutSha256'] == source['stdout'] &&
        first.first.events.length == 12 &&
        second.first.events.length == 16,
    name,
  );
  for (final s in [...first, ...second]) {
    final image = warm.singleWhere((r) => r['arm'] == s.arm);
    require(s.text == image['text'] && s.size == image['size'], [
      s.arm,
      name,
      s.text,
      image['text'],
    ]);
  }
  write(host, name, 'warm', 1, first, application: true);
  write(host, name, 'run', sdkRun['work'], second, application: true);
}

void collectApps({bool complete = false, Reader read = hosts}) {
  for (final host in read('applications', complete: complete)) {
    final source = host.rows('inputs');
    final builds = host.rows('fresh');
    final records = host.rows('warm');
    for (final name in names) {
      validate(host, name, builds, source, records);
    }
  }
  for (final host in read('sums', complete: complete)) {
    validate(
      host,
      'sums',
      host.rows('fresh'),
      host.rows('inputs'),
      host.rows('warm'),
    );
  }
  checks.save();
}

void main() {
  collectApps();
  sdk.save();
}
