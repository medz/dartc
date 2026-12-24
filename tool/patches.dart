/// Tells whether the patched packages of a checkout are those of its patches.
library;

import 'dart:convert';
import 'dart:io';

/// Why the packages that `patches/` changes are not as [checkout] says now,
/// and how to mend each, or null when they are. `patchwork apply` leaves a
/// package that it applied before as it is, though its patch changed since.
String? stalePatches([Directory? checkout]) {
  final result = Process.runSync(Platform.resolvedExecutable, [
    'run',
    'patchwork',
    'status',
    '--json',
  ], workingDirectory: checkout?.path);
  final said = result.stdout as String;
  final start = said.indexOf('{');
  if (result.exitCode != 0 || start < 0) {
    return 'patchwork does not tell the state of the patches:\n'
        '$said${result.stderr}';
  }
  final status = jsonDecode(said.substring(start)) as Map<String, Object?>;
  final problems = status['problems'] as List<Object?>;
  final waiting = status['needsApply'] as List<Object?>;
  if (problems.isEmpty && waiting.isEmpty) return null;
  return [
    'The patched packages are not those of patches/.',
    for (final problem in problems.cast<Map<String, Object?>>())
      '${problem['package']}: ${problem['message']} ${problem['hint']}',
    if (waiting.isNotEmpty) 'Run dart run patchwork apply.',
  ].join('\n');
}
