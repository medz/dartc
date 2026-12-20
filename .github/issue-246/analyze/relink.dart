import 'dart:convert';
import 'dart:io';

import 'common.dart';
import 'identity.dart' as identity;
import 'seven.dart' as seven;
import 'sums.dart' as sums;

void compareFile(
  Sample original,
  Sample copy,
  String key, {
  bool external = false,
  String? expected,
  String? actual,
}) {
  final a = '${original.path}/$key';
  final b = '${copy.path}/$key';
  final one = digest(a), two = digest(b);
  require(
    (expected == null || one == expected) && (actual == null || two == actual),
    key,
  );
  var note = 'identical';
  if (one != two) {
    require(external, key);
    note = identity.difference(
      File(a).readAsBytesSync(),
      File(b).readAsBytesSync(),
      key,
    );
  }
  identity.record(copy, copy.suite, key, one, two, note);
}

void callers(Sample original, Sample copy, String tool, List<Row> rows) {
  final ref = identity.activity(copy.host, 'matrix');
  final kinds = copy.suite == 'seven' ? seven.kinds : ['shared'];
  final matrix = copy.rows('matrix');
  seven.producer(copy, ref, matrix, products: kinds);
  for (final image in matrix.where((r) => r['stage'] == 'linked')) {
    final key = (image['file'] as String).split('/build/results/').last;
    compareFile(original, copy, key, actual: image['sha256']);
  }
  if (copy.suite != 'seven') {
    compareFile(original, copy, 'load.o');
    return;
  }
  for (final kind in kinds) {
    for (final name in ['original', 'repeat']) {
      compareFile(original, copy, '$kind/$name.o');
    }
    for (final arm in seven.arms) {
      final lib = rows.singleWhere(
        (r) => r['seven'] == kind && r['arm'] == arm,
      );
      seven.checkCaller(copy, rows, lib, tool);
    }
  }
}

void lists(Sample original, Sample copy, String tool, List<Row> rows) {
  final entries = rows.where((r) => r['nodes'] != null);
  require(entries.length == 24, copy.path);
  final baseline = original.rows('native');
  for (final image in entries) {
    final id = image['nodes'] as String;
    sums.checkBody(tool, copy, id, image, rows);
    if (image['arm'] != 'dartc') continue;
    final source = rows.singleWhere(
      (r) => r['named'] == '${image["file"]}-symbols',
    );
    final ref = baseline.singleWhere((r) => r['named'] == source['named']);
    require(source['textDigest'] == ref['textDigest'], id);
    for (final file in ['caller.o', 'default', 'strict-symbols']) {
      compareFile(original, copy, '$id/$file');
    }
  }
}

void compare(String tool, Sample result, String name) {
  final original = identity.activity(result.host, name);
  final copy = Sample(result.host, '${result.path}/$name', name, result.job);
  final rows = copy.rows('native');
  final baseline = original.rows('native');
  String checks(List<Row> records) => jsonEncode(
    records
        .where(
          (r) =>
              r['execute'] != null ||
              r['source'] != null ||
              r['command'] != null,
        )
        .map((r) => r['command'] == null ? r : [r['command'], r['exit']])
        .toList(),
  );
  require(checks(rows) == checks(baseline), [
    copy.path,
    'commands, inputs or runs',
  ]);
  final launches = rows.where((r) => r['execute'] != null);
  final cases = {'seven': 63, 'sums': 30, 'range': 24};
  require(
    launches.length == cases[name] &&
        launches.every((r) => r['code'] == 0 && r['stderr'] == ''),
    name,
  );
  if (name != 'range') callers(original, copy, tool, rows);
  if (name != 'seven') lists(original, copy, tool, rows);
  final products = rows.where((r) => r['sha256'] != null);
  const counts = {'seven': 27, 'sums': 33, 'range': 24};
  require(products.length == counts[name], name);
  final seen = <String>{};
  for (final row in products) {
    final file = row['file'] as String;
    final key = file.split('/build/results/').last;
    final ref = baseline.singleWhere(
      (e) => e['file'] == file && e['sha256'] != null,
    );
    require(
      seen.add(key) &&
          row['size'] == ref['size'] &&
          row['text'] == ref['text'] &&
          row['arm'] == ref['arm'],
      key,
    );
    // Only external inputs may have ar dates or temporary .o suffixes.
    compareFile(
      original,
      copy,
      key,
      expected: ref['sha256'],
      actual: row['sha256'],
      external: row['arm'] != 'dartc' || row['loads'] != null,
    );
  }
}

void main(List<String> args) {
  final [tool, attempt, revision] = args;
  identity.initialize('relink', attempt, revision);
  for (final label in labels.entries) {
    final host = identity.verify(label, 'relink');
    for (final name in ['sums', 'range', 'seven']) {
      compare(tool, host, name);
    }
    print('${host.host} ${host.job}');
  }
  identity.table.save();
}
