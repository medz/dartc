/// Tells whether the patched packages of a checkout are those of its patches.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dartc_digest/dartc_digest.dart';

/// Why the packages that `patches/` changes are not as [checkout] says now,
/// and how to mend each, or null when they are. `patchwork apply` leaves a
/// package that it applied before as it is, though its patch changed since.
/// This reads what patchwork wrote when it applied each patch, so that it
/// needs no SDK, as a compiled `tool/build.dart` has none.
String? stalePatches([Directory? checkout]) {
  final root = (checkout ?? Directory.current).uri;
  final directory = Directory.fromUri(root.resolve('patches/'));
  if (!directory.existsSync()) return null;
  final mends = <String>[];
  for (final patch in directory.listSync().whereType<File>()) {
    final file = patch.uri.pathSegments.last;
    if (!file.endsWith('.patch')) continue;
    final name = file.substring(0, file.length - '.patch'.length);
    final package = name.split('@').first;
    final applied = File.fromUri(
      root.resolve('.dart_tool/patchwork/$name/.patchwork/applied.json'),
    );
    if (!applied.existsSync()) {
      mends.add('$file is not applied: run dart run patchwork apply.');
    } else if (jsonDecode(applied.readAsStringSync())
        case {'patchSha256': final String digest}
        when digest != hexOf(sha256(patch.readAsBytesSync()))) {
      mends.add(
        '$file changed since it was applied: run dart run patchwork undo '
        '$package, dart pub get, then dart run patchwork apply $package.',
      );
    }
  }
  if (mends.isEmpty) return null;
  mends.sort();
  return [
    'The patched packages are not those of patches/.',
    ...mends,
  ].join('\n');
}
