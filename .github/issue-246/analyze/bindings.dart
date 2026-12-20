// Recheck the saved SSA images and callers after the full ZIPs expire.
// The matrix has 13 native SSA inputs per mode. Also check the measured
// selection callers against the verified standalone arithmetic objects.
import 'dart:io';

import 'common.dart';
import 'matrix.dart' as matrix;
import 'selection.dart' as selection;
import 'wrappers.dart' as wrappers;

void main(List<String> args) {
  out = Directory('$root/recalculated')..createSync(recursive: true);
  final raw = verifyFiles('raw');
  final images = verifyFiles('bindings');
  require(images.length == 722, images.length);
  final published = File('$root/report/matrix.csv').readAsLinesSync().toSet();
  final saved = inputs('matrix', true, (path, artifact) {
    require(
      raw.contains('$path/matrix.jsonl') &&
          raw.contains('$path/owners.log') &&
          images.contains('$path/matrix/mir-default/sums/exe/sums') &&
          path.endsWith('/${artifact["name"]}'),
      path,
    );
  });
  final timed = inputs('seven', true, (path, artifact) {
    require(
      raw.contains('$path/native.jsonl') &&
          images.contains('$path/object/dartc/repeat') &&
          path.endsWith('/${artifact["name"]}'),
      path,
    );
  }).toList();
  var count = 0;
  for (final host in saved) {
    final rows = host.rows('matrix');
    selection.inspect(
      args.single,
      timed.singleWhere((s) => s.host == host.host),
      host,
    );
    for (final mir in ['mir', 'plain']) {
      for (final mode in ['default', 'strict']) {
        final prefix = '$mir-$mode';
        for (final id in [
          '$prefix/sums/exe',
          for (final name in ['direct', 'record', 'select', 'steps'])
            for (final kind in ['object', 'static', 'shared'])
              '$prefix/$name/$kind',
        ]) {
          final (calls, named, refused, fields) = matrix.observation(
            host,
            rows,
            id,
          );
          require(
            !refused &&
                calls > 0 &&
                fields[3] == 'ssa' &&
                named == !id.endsWith('/exe') &&
                published.contains(fields.map(quote).join(',')),
            id,
          );
          count++;
        }
        wrappers.check(args.single, host, prefix, rows);
      }
    }
  }
  require(count == 156, count);
  selection.table.save();
  require(
    digest('${out.path}/selection.csv') == digest('$root/report/selection.csv'),
    'selection',
  );
  wrappers.prove();
  wrappers.table.save();
  require(
    digest('${out.path}/wrappers.csv') == digest('$root/report/wrappers.csv'),
    'wrappers',
  );
  print('Confirmed $count SSA images with their caller records');
}
