// Recompute statistics from the preserved text only. This command never
// produces image or ownership observations. Those need the Actions ZIPs.
import 'dart:io';

import 'applications.dart';
import 'common.dart';
import 'hosts.dart';
import 'metrics.dart';
import 'native.dart' as native;
import 'ordinary.dart';
import 'probes.dart';
import 'secondary.dart';
import 'self.dart';

void main() {
  out = Directory('$root/recalculated')..createSync(recursive: true);
  final files = verifyFiles('raw');
  Iterable<Sample> saved(String name, {bool complete = true}) {
    require(complete, name);
    return inputs(name, true, (path, artifact) {
      require(
        files.contains('$path/prepare.log') &&
            path.endsWith('/${artifact["name"]}'),
        path,
      );
    });
  }

  inventory(complete: true, read: saved);
  final local = Sample('macos-arm64', '$root/metal/recheck', 'M3-Max', 0);
  native.references(local, local.rows('recheck'), 'recheck');
  collectApps(complete: true, read: saved);
  native.collect(complete: true, read: saved);
  secondary(complete: true, read: saved);
  probes(complete: true, read: saved);
  sdk.save();
  allRows.save();
  compiler(complete: true, read: saved);
  ordinary(saved('ordinary').single);
  for (final name in [
    'hosts.csv',
    'applications.csv',
    'native.csv',
    'decisions.csv',
    'schedule.csv',
    'receipts.md',
    'variants.csv',
    'threshold.csv',
    'probes.csv',
    'sdk.csv',
    'details.csv',
    'self.csv',
    'builds.csv',
    'ordinary.csv',
  ]) {
    require(digest('${out.path}/$name') == digest('$root/report/$name'), name);
  }
  print('All 14 numerical reports matched');
}
