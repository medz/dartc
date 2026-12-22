/// Totals from the JSON reports of a co19 preset, per compiler that built the
/// run-time tests, and how many of them `pub/` refused for each reason.
///
/// With `--check` the reports must cover each entry of the pinned suite once,
/// and code built by `pub/` must have passed a run-time test. An individual
/// shard may contain only static errors and programs that SSA cannot build yet.
library;

import 'dart:convert';
import 'dart:io';

import '../test/support/co19_files.dart';

void main(List<String> reports) {
  final check = reports.firstOrNull == '--check';
  if (check) reports = reports.sublist(1);
  if (reports.isEmpty) {
    stderr.writeln(
      'Usage: dart run tool/co19_report.dart [--check] <report.json>...',
    );
    exit(64);
  }
  final tests = [for (final path in reports) ..._tests(path)];
  if (check) _requireComplete(tests);
  final results = _summary(tests);
  _printRefusals(tests);
  if (check && !results['runtime, ssa']!.containsKey('pass')) {
    stderr.writeln('No co19 run-time test passed with code built by pub/.');
    exitCode = 1;
  }
}

typedef _Test = ({String name, String result, Map<String, Object?> facts});

void _requireComplete(List<_Test> tests) {
  final missing = co19Files().toSet();
  for (final test in tests) {
    if (!missing.remove(test.name)) {
      throw StateError('Unexpected or repeated co19 result for ${test.name}.');
    }
  }
  if (missing.isNotEmpty) {
    throw StateError(
      'Missing ${missing.length} co19 results, including ${missing.first}.',
    );
  }
}

/// Prints and gives how many tests of each kind had each result.
Map<String, Map<String, int>> _summary(List<_Test> tests) {
  final results = {
    for (final kind in [
      'runtime, ssa',
      'runtime, legacy',
      'runtime, not built',
      'static',
      'out of scope',
    ])
      kind: <String, int>{},
  };
  for (final (name: _, :result, :facts) in tests) {
    final kind = switch (facts['kind']) {
      'runtime' => 'runtime, ${facts['backend'] ?? 'not built'}',
      final kind => kind ?? 'out of scope',
    };
    results[kind]!.update(result, (n) => n + 1, ifAbsent: () => 1);
  }
  print('| tests | pass | fail | skip |');
  print('| --- | ---: | ---: | ---: |');
  results.forEach((kind, counts) {
    print(
      '| $kind | ${counts['pass'] ?? 0} | ${counts['fail'] ?? 0} '
      '| ${counts['skip'] ?? 0} |',
    );
  });
  return results;
}

/// Prints the reasons of the refusals, the most frequent first.
void _printRefusals(List<_Test> tests) {
  final counts = <String, int>{};
  for (final test in tests) {
    if (test.facts['refused'] case final String reason) {
      counts.update(reason, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  if (counts.isEmpty) return;
  print('\n| refused by pub/ | tests |');
  print('| --- | ---: |');
  final reasons = counts.entries.toList()..sort((a, b) => b.value - a.value);
  for (final MapEntry(key: reason, value: count) in reasons) {
    print('| $reason | $count |');
  }
}

/// The result of each test in the JSON report at [path], and what it printed
/// on `co19` lines. A suite that fails to load, or a report that stops before
/// the run is done, stops the report.
Iterable<_Test> _tests(String path) sync* {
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
          name: names[id]!,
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
