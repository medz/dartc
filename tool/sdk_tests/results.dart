/// What the tests of the Dart SDK gave, and what each failure means.
library;

import 'dart:convert';
import 'dart:io';

/// How one test ended. `failure` says why it did not pass.
typedef TestResult = ({String digest, Outcome outcome, String? failure});

enum Outcome() {
  pass,
  fail,

  /// It is not for dartc.
  skip,

  /// It fails with the official `dart` on this host too.
  official,
}

/// Why dartc may fail a test.
enum Verdict() {
  /// dartc breaks what the language or the documentation says.
  defect,

  /// The test expects what neither of them says.
  detail,

  /// The test contradicts one of them.
  upstream,

  /// dartc leaves out what the test needs.
  absent,
}

/// The last result of each test, by name.
final class Results({
  required final String release,
  required final String commit,
  required final String dartc,
  required final Map<String, TestResult> tests,

  /// When the run that wrote them began, if it says.
  final DateTime? began,
}) {
  /// What [file] holds, or null if there is none.
  static Results? read(File file) {
    if (!file.existsSync()) return null;
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    return Results(
      release: json['release']! as String,
      commit: json['commit']! as String,
      dartc: json['dartc']! as String,
      began: switch (json['began']) {
        final String began => DateTime.parse(began),
        _ => null,
      },
      tests: {
        for (final MapEntry(:key, :value)
            in (json['tests']! as Map<String, Object?>).entries)
          key: switch (value) {
            [
              final String digest,
              final String outcome,
              final String? failure,
            ] =>
              (
                digest: digest,
                outcome: Outcome.values.byName(outcome),
                failure: failure,
              ),
            _ => throw FormatException('Not a result', value),
          },
      },
    );
  }

  void write(File file) => file.writeAsStringSync(
    jsonEncode({
      'release': release,
      'commit': commit,
      'dartc': dartc,
      'began': ?began?.toUtc().toIso8601String(),
      'tests': {
        for (final MapEntry(:key, :value) in tests.entries)
          key: [value.digest, value.outcome.name, value.failure],
      },
    }),
  );
}

/// One entry of `verdicts.json`. It holds as long as the test has [digest] and
/// fails with one of [failures], since a test ends at its first failure. One
/// that ends with `…` stands for every failure that begins as it does, for a
/// failure that quotes what dartc may change, such as the frames of a stack
/// trace.
final class Judgment(final Map<String, Object?> json) {
  late final String digest = json['digest']! as String;
  late final List<Object?> failures = json['failures']! as List;
  late final Verdict verdict = Verdict.values.byName(
    json['verdict']! as String,
  );
  late final String reason = json['reason']! as String;
  late final String? basis = json['basis'] as String?;

  static Map<String, Judgment> read() => {
    for (final MapEntry(:key, :value) in (jsonDecode(
      File('tool/sdk_tests/verdicts.json').readAsStringSync(),
    ) as Map<String, Object?>).entries)
      key: Judgment(value! as Map<String, Object?>),
  };

  bool covers(TestResult result) {
    final failure = result.failure;
    if (result.digest != digest || failure == null) return false;
    for (final known in failures.cast<String>()) {
      if (known == failure) return true;
      if (known.endsWith('…') &&
          failure.startsWith(known.substring(0, known.length - 1))) {
        return true;
      }
    }
    return false;
  }
}

/// The failures in [results] that no verdict of [judgments] covers, by name.
Map<String, TestResult> unjudged(
  Results results,
  Map<String, Judgment> judgments,
) => {
  for (final MapEntry(:key, :value) in results.tests.entries)
    if (value.outcome == Outcome.fail &&
        !(judgments[key]?.covers(value) ?? false))
      key: value,
};

/// The failures in [results] that a change of dartc should end, each of which
/// has an open issue: the defects and those that no verdict of [judgments]
/// covers.
Set<String> unsettled(Results results, Map<String, Judgment> judgments) => {
  ...unjudged(results, judgments).keys,
  for (final MapEntry(:key, :value) in results.tests.entries)
    if (value.outcome == Outcome.fail &&
        judgments[key]?.verdict == Verdict.defect)
      key,
};

/// The report as Markdown.
String report(Results results, Map<String, Judgment> judgments) {
  final open = unjudged(results, judgments);
  final libraries = <String, Map<String, int>>{'all': {}};
  for (final MapEntry(key: name, value: result) in results.tests.entries) {
    final column = switch (result.outcome) {
      Outcome.fail when open.containsKey(name) => 'not judged',
      Outcome.fail => judgments[name]!.verdict.name,
      final outcome => outcome.name,
    };
    for (final library in ['all', libraryOf(name)]) {
      libraries
          .putIfAbsent(library, () => {})
          .update(column, (count) => count + 1, ifAbsent: () => 1);
    }
  }
  const columns = [
    'pass',
    'defect',
    'not judged',
    'detail',
    'upstream',
    'absent',
    'official',
    'skip',
  ];
  final passed = [
    for (final name in judgments.keys)
      if (results.tests[name]?.outcome == Outcome.pass) name,
  ];
  return [
    'Dart SDK ${results.release} (${results.commit}), '
        'dartc ${results.dartc}',
    '',
    '| library | compatible | ${columns.join(' | ')} |',
    '| --- |${' ---: |' * (columns.length + 1)}',
    for (final MapEntry(:key, value: counts) in libraries.entries)
      '| $key | ${_share(counts)} '
          '| ${[for (final column in columns) counts[column] ?? 0].join(' | ')} |',
    if (open.isNotEmpty) ...[
      '',
      '| not judged | failure |',
      '| --- | --- |',
      for (final MapEntry(:key, :value) in open.entries)
        '| $key | `${value.failure!.replaceAll('|', r'\|')}` |',
    ],
    if (passed.isNotEmpty) ...[
      '',
      '| passes, but has a verdict |',
      '| --- |',
      for (final name in passed) '| $name |',
    ],
    '',
  ].join('\n');
}

/// The share of the tests that apply to dartc which pass.
String _share(Map<String, int> counts) {
  final passed = counts['pass'] ?? 0;
  final all = passed + (counts['defect'] ?? 0) + (counts['not judged'] ?? 0);
  return all == 0 ? '' : '${(100 * passed / all).toStringAsFixed(1)}%';
}

/// The library that the test called [name] is for, or the language.
String libraryOf(String name) => switch (name.split('/')) {
  ['corelib', ...] => 'dart:core',
  ['language', ...] => 'the language',
  ['lib', final library, ...] => 'dart:$library',
  ['standalone', 'io', ...] => 'dart:io',
  _ => 'no single one',
};
