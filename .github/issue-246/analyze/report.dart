import 'applications.dart';
import 'common.dart';
import 'images.dart';
import 'metrics.dart';
import 'native.dart' as native;
import 'probes.dart';
import 'secondary.dart';

void main(List<String> args) {
  final complete = args.contains('complete');
  final local = Sample('macos-arm64', '$root/metal/recheck', 'M3-Max', 0);
  native.references(local, local.rows('recheck'), 'recheck');
  process(local, local.rows('native'));
  collectApps(complete: complete);
  native.collect(complete: complete);
  secondary(complete: complete);
  inspect(complete: complete);
  probes(complete: complete);
  sdk.save();
  allRows.save();
}
