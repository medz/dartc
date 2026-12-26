/// Keeps one issue for each test of the Dart SDK that dartc fails. It is open
/// while the failure waits for a verdict or is a defect to fix, and closes when
/// the test passes or the verdict says that dartc stays as it is. A test that
/// fails again gets its issue back, and never a second one.
///
/// It needs no package, so it runs where no test does, with a token of its
/// own.
library;

import 'dart:convert';
import 'dart:io';

import 'results.dart';

const _label = 'sdk test';
const _waiting = 'needs verdict';

/// More failures than this that are new or back have one cause, which is
/// likely the host.
const _limit = 40;

/// The issue of a test, and whether it waits for a verdict.
typedef Issue = ({
  int number,
  String body,
  bool isOpen,
  bool waits,
  DateTime? closed,
});

/// A fix closes an issue within this time of its commit. Results of a commit
/// that is older than that say nothing about an issue that closed since.
const _fixToClose = Duration(minutes: 1);

/// What is to do with the issue of a test. Without a number it has none yet.
/// A body, a label for the wait or a comment that is null stays as it is.
typedef Step = ({
  String name,
  int? number,
  Change change,
  String? body,
  bool? waits,
  String? comment,
});

enum Change() {
  create,
  reopen,
  update,
  close,
}

void main(List<String> arguments) {
  final results = Results.read(File(arguments.single))!;
  final tested = DateTime.parse(
    _gh([
      ...['api', 'repos/{owner}/{repo}/commits/${results.dartc}'],
      ...['--jq', '.commit.committer.date'],
    ]).trim(),
  );
  final plan = steps(results, Judgment.read(), _issues(), tested);
  final fresh = [
    for (final step in plan)
      if (step.change case Change.create || Change.reopen) step.name,
  ];
  if (fresh.length > _limit) {
    throw StateError('${fresh.length} new failures, such as ${fresh.first}');
  }
  for (final step in plan) {
    final number = '${step.number}';
    switch (step.change) {
      case Change.create:
        _gh([
          ...['issue', 'create', '--title', _title(step.name)],
          ...['--body-file', '-', '--label', _label],
          if (step.waits ?? false) ...['--label', _waiting],
        ], step.body);
      case Change.close:
        _gh(['issue', 'close', number, '--comment', step.comment!]);
      case Change.reopen || Change.update:
        if (step.change == Change.reopen) {
          _gh(['issue', 'reopen', number, '--comment', step.comment!]);
        }
        if (step.body case final body?) {
          _gh(['issue', 'edit', number, '--body-file', '-'], body);
        }
        if (step.waits case final waits?) {
          final option = waits ? '--add-label' : '--remove-label';
          _gh(['issue', 'edit', number, option, _waiting]);
        }
        if (step.change == Change.update && step.comment != null) {
          _gh(['issue', 'comment', number, '--body', step.comment!]);
        }
    }
  }
}

/// What brings [issues], by the name of the test, in line with [results] of
/// the commit made at [tested]. An issue that closed after that commit stays
/// closed, since the results are from before what closed it.
List<Step> steps(
  Results results,
  Map<String, Judgment> judgments,
  Map<String, Issue> issues,
  DateTime tested,
) {
  final open = unsettled(results, judgments);
  final waiting = unjudged(results, judgments);
  final steps = <Step>[];
  for (final name in open) {
    final body = _body(name, results.tests[name]!, results);
    final waits = waiting.containsKey(name);
    final issue = issues[name];
    if (issue == null) {
      steps.add((
        name: name,
        number: null,
        change: .create,
        body: body,
        waits: waits,
        comment: null,
      ));
      continue;
    }
    if (issue.closed case final closed?
        when !issue.isOpen && closed.isAfter(tested.add(_fixToClose))) {
      continue;
    }
    final changed = issue.body.trim() != body.trim();
    if (issue.isOpen && !changed && issue.waits == waits) continue;
    steps.add((
      name: name,
      number: issue.number,
      change: issue.isOpen ? .update : .reopen,
      body: changed ? body : null,
      waits: issue.waits == waits ? null : waits,
      comment: !issue.isOpen
          ? 'It fails again with dartc ${results.dartc}.'
          : issue.waits && !waits
          ? _explained(judgments[name]!)
          : null,
    ));
  }
  for (final MapEntry(key: name, value: issue) in issues.entries) {
    if (!issue.isOpen || open.contains(name)) continue;
    final result = results.tests[name];
    steps.add((
      name: name,
      number: issue.number,
      change: .close,
      body: null,
      waits: null,
      comment: switch (result?.outcome) {
        Outcome.pass => 'It passes with dartc ${results.dartc}.',
        Outcome.fail => _explained(judgments[name]!),
        null => 'Dart SDK ${results.release} no longer has this test.',
        Outcome.skip ||
        Outcome.official => 'It does not apply: ${result!.failure}.',
      },
    ));
  }
  return steps;
}

String _explained(Judgment judgment) => [
  'Judged as `${judgment.verdict.name}`: ${judgment.reason}',
  if (judgment.basis case final basis?) 'See $basis.',
  if (judgment.verdict == Verdict.defect)
    'This issue stays open until the test passes.',
].join(' ');

String _title(String name) => 'SDK test fails: $name';

/// The issues of this tool, by the name of the test. Where a test has
/// several, it is the open one, or else the one that was opened last.
Map<String, Issue> _issues() {
  final issues = <String, Issue>{};
  final listed = jsonDecode(
    _gh([
      ...['issue', 'list', '--state', 'all', '--limit', '5000'],
      ...['--label', _label],
      ...['--json', 'number,title,body,state,labels,closedAt'],
    ]),
  ) as List;
  for (final issue in listed) {
    if (issue
        case {
          'number': final int number,
          'title': final String title,
          'body': final String body,
          'state': final String state,
          'labels': final List<Object?> labels,
          'closedAt': final String? closed,
        }
        when title.startsWith(_title(''))) {
      final name = title.substring(_title('').length);
      final found = (
        number: number,
        body: body,
        isOpen: state == 'OPEN',
        waits: labels.any((label) => label is Map && label['name'] == _waiting),
        closed: closed == null ? null : DateTime.parse(closed),
      );
      final other = issues[name];
      if (other == null ||
          (found.isOpen == other.isOpen
              ? found.number > other.number
              : found.isOpen)) {
        issues[name] = found;
      }
    }
  }
  return issues;
}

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
