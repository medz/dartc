/// Keeps an issue open for each failure in a file of results that nobody has
/// judged, and closes those that are judged or pass again.
///
/// It needs no package, so it runs where no test does, with a token of its
/// own.
library;

import 'dart:convert';
import 'dart:io';

import 'results.dart';

const _label = 'sdk test';

/// More new failures than this have one cause, which is likely the host.
const _limit = 40;

void main(List<String> arguments) {
  final results = Results.read(File(arguments.single))!;
  final judgments = Judgment.read();
  final open = unjudged(results, judgments);
  final issues = _openIssues();
  final fresh = open.keys.where((name) => !issues.containsKey(name)).toList();
  if (fresh.length > _limit) {
    throw StateError('${fresh.length} new failures, such as ${fresh.first}');
  }
  for (final MapEntry(key: name, value: result) in open.entries) {
    final body = _body(name, result, results);
    if (issues[name] case (:final number, body: final old)) {
      if (old.trim() != body.trim()) {
        _gh(['issue', 'edit', '$number', '--body-file', '-'], body);
      }
    } else {
      _gh([
        ...['issue', 'create', '--title', _title(name), '--body-file', '-'],
        ...['--label', _label, '--label', 'needs verdict'],
      ], body);
    }
  }
  for (final MapEntry(key: name, value: (:number, body: _)) in issues.entries) {
    final result = results.tests[name];
    final comment = switch (result?.outcome) {
      Outcome.pass => 'It passes with dartc ${results.dartc}.',
      _ when open.containsKey(name) => null,
      Outcome.fail => _explained(judgments[name]!),
      null => 'Dart SDK ${results.release} no longer has this test.',
      Outcome.skip ||
      Outcome.official => 'It does not apply: ${result!.failure}.',
    };
    if (comment != null) _close(number, comment);
  }
  _closeDefects(results, judgments);
}

/// Closes the issue of a defect once all tests that it made fail pass.
void _closeDefects(Results results, Map<String, Judgment> judgments) {
  final tests = <int, List<String>>{};
  for (final MapEntry(:key, :value) in judgments.entries) {
    if (value.issue case final issue?) (tests[issue] ??= []).add(key);
  }
  for (final MapEntry(key: number, value: names) in tests.entries) {
    if (names.any((name) => results.tests[name]?.outcome != Outcome.pass)) {
      continue;
    }
    final state = _gh(['issue', 'view', '$number', '--json', 'state']);
    if (!state.contains('OPEN')) continue;
    _close(
      number,
      'With dartc ${results.dartc} these tests of the Dart SDK pass: '
      '${names.join(', ')}.',
    );
  }
}

String _explained(Judgment judgment) => [
  'Judged as `${judgment.verdict.name}`: ${judgment.reason}',
  if (judgment.basis case final basis?) 'See $basis.',
  if (judgment.issue case final issue?) 'Continued in #$issue.',
].join(' ');

String _title(String name) => 'SDK test fails: $name';

/// The open issues of this tool, by the name of the test.
Map<String, ({int number, String body})> _openIssues() => {
  for (final issue in jsonDecode(
    _gh([
      ...['issue', 'list', '--state', 'open', '--limit', '1000'],
      ...['--label', _label, '--json', 'number,title,body'],
    ]),
  ) as List)
    if (issue
        case {
          'number': final int number,
          'title': final String title,
          'body': final String body,
        }
        when title.startsWith(_title('')))
      title.substring(_title('').length): (number: number, body: body),
};

String _body(String name, TestResult result, Results results) {
  final path = '${name.split('_test').first}_test.dart';
  return '''
[`tests/$path`](https://github.com/dart-lang/sdk/blob/${results.release}/tests/$path) of Dart SDK ${results.release} passes with the official `dart` on the same host and fails with dartc:

```text
${result.failure}
```

This does not say yet which of the two is right. [How to judge it](https://github.com/medz/dartc/blob/main/CONTRIBUTING.md#tests-of-the-dart-sdk).

dartc at ${results.dartc}. The test has the digest `${result.digest}`.
''';
}

void _close(int number, String comment) =>
    _gh(['issue', 'close', '$number', '--comment', comment]);

String _gh(List<String> arguments, [String? input]) {
  final directory = Directory.systemTemp.createTempSync('sdk-issue-');
  try {
    final body = File('${directory.path}/body')..writeAsStringSync(input ?? '');
    final result = Process.runSync('gh', [
      for (final argument in arguments) argument == '-' ? body.path : argument,
    ]);
    if (result.exitCode != 0) {
      throw ProcessException('gh', arguments, '${result.stderr}');
    }
    return result.stdout as String;
  } finally {
    directory.deleteSync(recursive: true);
  }
}
