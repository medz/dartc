/// Totals of co19 runs, from the JSON reports of `dart test -P conformance`
/// or `-P conformance-mixed`, as Markdown: results by kind of test, the
/// backends that built the run-time tests, and the share of their functions
/// that `pub/` built.
///
/// Check execution across a complete suite. An individual shard may contain
/// only static errors and programs that SSA cannot build yet.
library;

import 'dart:convert';
import 'dart:io';

void main(List<String> reports) {
  final mixed = reports.firstOrNull == '--check-mixed';
  final check = mixed || reports.firstOrNull == '--check-pub';
  if (check) reports = reports.sublist(1);
  if (reports.isEmpty) {
    stderr.writeln(
      'Usage: dart run tool/co19_report.dart [--check-pub|--check-mixed] '
      '<report.json>...',
    );
    exit(64);
  }
  final tests = [for (final path in reports) ..._tests(path)];
  final results = <String, Map<String, int>>{};
  final backends = <String, int>{};
  var pub = 0, all = 0;
  var ranSsa = false;
  for (final test in tests) {
    final kind = test.facts['kind'] as String? ?? 'out of scope';
    final kinds = results.putIfAbsent(kind, () => {});
    kinds[test.result] = (kinds[test.result] ?? 0) + 1;
    if (kind == 'runtime' && test.result == 'pass') {
      // Only the mixed run reports ownership. The strict run requires SSA.
      ranSsa |= mixed
          ? (test.facts['pub'] as int? ?? 0) > 0
          : !test.facts.containsKey('backend');
    }
    if (test.facts['backend'] case final String backend) {
      backends[backend] = (backends[backend] ?? 0) + 1;
      pub += test.facts['pub'] as int;
      all += test.facts['all'] as int;
    }
  }
  print('| tests | pass | fail | skip |');
  print('| --- | ---: | ---: | ---: |');
  for (final kind in ['runtime', 'static', 'out of scope']) {
    final counts = results[kind] ?? const {};
    print(
      '| $kind | ${counts['pass'] ?? 0} | ${counts['fail'] ?? 0} '
      '| ${counts['skip'] ?? 0} |',
    );
  }
  if (all > 0) {
    final built = [
      for (final backend in ['ssa', 'mixed', 'legacy'])
        '${backends[backend] ?? 0} $backend',
    ].join(', ');
    print('\nRun-time tests built: $built.');
    print(
      '`pub/` built $pub of their $all functions '
      '(${(100 * pub / all).toStringAsFixed(1)}%).',
    );
  }
  if (check && !ranSsa) {
    stderr.writeln('No co19 run-time test passed with code built by pub/.');
    exitCode = 1;
  }
}

/// The result of each test in the JSON report at [path], and what it printed
/// on `co19` lines. A suite that fails to load, or a report that stops before
/// the run is done, stops the report.
Iterable<({String result, Map<String, Object?> facts})> _tests(
  String path,
) sync* {
  final names = <int, String>{};
  final facts = <int, Map<String, Object?>>{};
  var done = false;
  for (final line in File(path).readAsLinesSync()) {
    if (!line.startsWith('{')) continue;
    final event = jsonDecode(line) as Map<String, Object?>;
    switch (event) {
      case {
        'type': 'testStart',
        'test': {'id': final int id, 'name': final String name},
      }:
        names[id] = name;
      case {
            'type': 'print',
            'testID': final int id,
            'message': final String message,
          }
          when message.startsWith('co19 '):
        facts
            .putIfAbsent(id, () => {})
            .addAll(jsonDecode(message.substring(5)) as Map<String, Object?>);
      case {
        'type': 'testDone',
        'testID': final int id,
        'result': final String result,
      }:
        if (names[id]!.startsWith('loading ') && result != 'success') {
          throw StateError('co19 could not load: ${names[id]}');
        }
        if (event['hidden'] == true) continue;
        yield (
          result: event['skipped'] == true
              ? 'skip'
              : result == 'success'
              ? 'pass'
              : 'fail',
          facts: facts[id] ?? const {},
        );
      case {'type': 'done'}:
        done = true;
    }
  }
  if (!done) throw StateError('$path stops before the run is done.');
}
