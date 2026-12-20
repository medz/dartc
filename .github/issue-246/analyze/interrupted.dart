// Isolate all observations obtained before the Linux symbol query failed.
// No interrupted rows can enter the completed-job counts.
import 'dart:convert';
import 'dart:io';

import 'common.dart';
import 'hosts.dart' as inventory;
import 'metrics.dart';
import 'native.dart' as native;
import 'seven.dart' as seven;
import 'sums.dart' as sums;

Sample first(Row source, Row artifact) {
  final suite = source['name'] as String;
  final name = artifact['name'] as String;
  final label = name.substring(suite.length + 1);
  final job = (source['jobs'] as List).cast<Row>().singleWhere(
    (e) => e['label'] == '$suite ($label)',
  );
  final path = '$root/raw/early/$name';
  require(
    job['completion'] == 'failure' &&
        source['fixed'] == base &&
        artifact['digest'] == 'sha256:${digest("$path.zip")}',
    artifact,
  );
  final sample = Sample(labels[label]!, path, '$suite-first', job['job']);
  inventory.collect(sample, source);
  return sample;
}

void observations(Sample sample, String suite, String tool) {
  final rows = sample.rows('native');
  final entry = hosts(
    'matrix',
    complete: true,
  ).singleWhere((s) => s.host == sample.host);
  final isLib = suite == 'seven';
  seven.producer(
    sample,
    entry,
    sample.rows('matrix'),
    products: isLib ? seven.kinds : ['shared'],
  );
  final measurements = sample.rows(suite);
  final costs = measurements.where((r) => r['kind'] == 'native');
  require(costs.length == (isLib ? 26 : 8), sample.path);
  if (isLib) {
    for (final kind in ['object', 'static']) {
      for (final arm in seven.arms) {
        final image = rows.singleWhere(
          (r) => r['seven'] == kind && r['arm'] == arm,
        );
        seven.checkCaller(sample, rows, image, tool);
      }
    }
  }
  for (final cost in costs) {
    if (isLib) {
      seven.measure(sample, rows, cost);
    } else {
      sums.checkCost(tool, sample, rows, cost);
    }
  }
  native.references(sample, measurements, suite);
}

void main(List<String> args) {
  out = Directory('$root/report/interrupted')..createSync(recursive: true);
  final batches = (jsonDecode(
    File('$root/interrupted.json').readAsStringSync(),
  ) as List).cast<Row>();
  for (final source in batches) {
    final artifacts = (source['artifacts'] as List).cast<Row>();
    require(artifacts.length == 2, source['name']);
    for (final a in artifacts) {
      observations(first(source, a), source['name'], args.single);
    }
  }
  inventory.index.save();

  decisions();
  timing.save();
  allRows.save();
  seven.table.save();
  sums.table.save();
  File('${out.path}/receipts.md').writeAsStringSync(native.blocks.toString());
}
