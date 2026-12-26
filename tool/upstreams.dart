/// Keeps an issue open for each checkout in `third_party` whose upstream has
/// changed what dartc uses of it, and closes it once `main` pins those changes.
///
/// Usage: dart tool/upstreams.dart [--dry-run]
///
/// It needs no package. It reads the history of an upstream without its files
/// and runs nothing of it. With `--dry-run` it prints what it would write and
/// calls no `gh`.
library;

import 'dart:convert';
import 'dart:io';

const _label = 'upstream update';

/// The commits and the places that an issue lists at most.
const _listed = 60;

/// A checkout that the repository pins, and what dartc uses of it.
final class Upstream(
  /// Where the checkout is in this repository.
  final String path,

  /// Its repository on GitHub, whose default branch is followed.
  final String repository,

  /// The directories of it that dartc reads. A commit that changes nothing
  /// below them changes nothing here, and is not reported.
  final List<String> used,

  /// Why only [used] counts, for the reader of the issue.
  final String why,

  /// What else a change that moves the pin has to do.
  final String then,
) {
  String get title => 'Upstream update: $repository';
}

/// Every checkout in `third_party`.
final upstreams = [
  Upstream(
    'third_party/language',
    'dart-lang/language',
    ['specification', 'accepted'],
    'The specification and the adopted features decide what dartc does. '
        'Proposals in `working` and `inactive`, the tools and the minutes '
        'decide nothing yet.',
    'The links to lines of the old commit have to name the new one, which '
        '`dart test test/code_rules_test.dart` checks.',
  ),
  Upstream(
    'third_party/co19',
    'dart-lang/co19',
    [
      'Language',
      'LanguageFeatures',
      'TypeSystem',
      'Utils',
      for (final library in _libraries) 'LibTest/$library',
    ],
    'These are the tests that `dart test -P conformance` runs and what they '
        'import. dartc leaves out the libraries of the web and mirrors, and '
        'the tests of the Dart VM.',
    'Run the Conformance workflow on the branch, and give each new failure a '
        'fix or an issue.',
  ),
];

/// The libraries whose tests in co19 are for dartc.
const _libraries = [
  'async',
  'collection',
  'convert',
  'core',
  'ffi',
  'io',
  'isolate',
  'math',
  'typed_data',
];

/// A commit of an upstream.
typedef Commit = ({String hash, String date, String title});

/// What an upstream has that the pinned commit lacks, below what dartc uses.
typedef Changes = ({
  Commit pinned,

  /// The newest first.
  List<Commit> commits,

  /// How many files changed below each place.
  Map<String, int> places,
});

/// An issue of this tool.
typedef Issue = ({int number, String body, bool open, bool declined});

void main(List<String> arguments) {
  final dry = arguments.contains('--dry-run');
  final missing = _checkouts().toSet().difference({
    for (final upstream in upstreams) upstream.path,
  });
  if (missing.isNotEmpty) {
    throw StateError('No upstream is told for ${missing.join(', ')}.');
  }
  for (final upstream in upstreams) {
    final changes = changesOf(upstream);
    final body = changes.commits.isEmpty ? null : bodyOf(upstream, changes);
    final issue = dry ? null : _latestIssue(upstream);
    final step = stepFor(issue, body);
    final short = changes.pinned.hash.substring(0, 7);
    print(
      '- `${upstream.path}` at `$short`: '
      '${changes.commits.length} commits to take, ${step.name} '
      '${issue == null ? 'an issue' : '#${issue.number}'}',
    );
    if (dry) {
      if (body != null) print('\n${upstream.title}\n\n$body');
      continue;
    }
    switch (step) {
      case Step.open:
        _gh([
          ...['issue', 'create', '--title', upstream.title],
          ...['--label', _label, '--body-file', '-'],
        ], body);
      case Step.rewrite:
        _gh(['issue', 'edit', '${issue!.number}', '--body-file', '-'], body);
      case Step.close:
        _gh([
          ...['issue', 'close', '${issue!.number}', '--comment'],
          '`${upstream.path}` is at ${changes.pinned.hash} now, which has '
              'all of it.',
        ]);
      case Step.keep:
    }
  }
}

/// What to do with the latest issue of an upstream.
enum Step() {
  open,
  rewrite,
  close,
  keep,
}

/// What makes [issue], the latest of an upstream, say [body], which is null
/// when the pinned commit lacks nothing.
///
/// An upstream has one open issue at most, which is rewritten as the upstream
/// goes on. One that somebody closed as not planned stays closed until the
/// upstream has more than it told.
Step stepFor(Issue? issue, String? body) {
  if (body == null) return issue?.open ?? false ? Step.close : Step.keep;
  if (issue == null) return Step.open;
  if (issue.open) {
    return issue.body.trim() == body.trim() ? Step.keep : Step.rewrite;
  }
  final same = _target(issue.body) == _target(body);
  return issue.declined && same ? Step.keep : Step.open;
}

/// The commit that [body] asks to pin, which its first line holds.
String? _target(String body) =>
    RegExp(r'^<!-- pin ([0-9a-f]{40}) -->').firstMatch(body)?[1];

/// The text of the issue that tells [changes] of [upstream].
String bodyOf(Upstream upstream, Changes changes) {
  final (:pinned, :commits, :places) = changes;
  final home = 'https://github.com/${upstream.repository}';
  final target = commits.first;
  String link(Commit commit) =>
      '[`${commit.hash.substring(0, 7)}`]($home/commit/${commit.hash})';
  final sorted = places.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return [
    '<!-- pin ${target.hash} -->',
    '`${upstream.path}` is at ${link(pinned)} of ${pinned.date}. Since then '
        '[${upstream.repository}]($home) has changed what dartc uses of it in '
        '${commits.length} ${commits.length == 1 ? 'commit' : 'commits'}, '
        'up to ${link(target)} of ${target.date}: '
        '[all changes]($home/compare/${pinned.hash}...${target.hash}).',
    '',
    'Only changes below ${upstream.used.map((used) => '`$used`').join(', ')} '
        'count. ${upstream.why}',
    '',
    '| Below | Files changed |',
    '| --- | ---: |',
    for (final MapEntry(:key, :value) in sorted.take(_listed))
      '| `$key` | $value |',
    if (sorted.length > _listed)
      '| ${sorted.length - _listed} other places | '
          '${sorted.skip(_listed).fold(0, (sum, place) => sum + place.value)} |',
    '',
    'The commits, the newest first:',
    '',
    // As code, a title links no issue and notifies nobody.
    for (final commit in commits.take(_listed))
      '- ${link(commit)} ${commit.date} `${commit.title.replaceAll('`', "'")}`',
    if (commits.length > _listed)
      '- and ${commits.length - _listed} before them',
    '',
    'To take them:',
    '',
    '```sh',
    'git submodule update --init ${upstream.path}',
    'git -C ${upstream.path} fetch origin ${target.hash}',
    'git -C ${upstream.path} checkout ${target.hash}',
    'git add ${upstream.path}',
    '```',
    '',
    '${upstream.then} This issue follows the upstream, and closes once '
        '`main` pins a commit that has all of this.',
    '',
  ].join('\n');
}

/// What the default branch of [upstream] has that the pinned commit lacks.
Changes changesOf(Upstream upstream) {
  final url = 'https://github.com/${upstream.repository}.git';
  final pin = _git(['rev-parse', 'HEAD:${upstream.path}']);
  final head = _git(['ls-remote', url, 'HEAD']).split(RegExp(r'\s')).first;
  if (head == pin) {
    return (pinned: (hash: pin, date: '', title: ''), commits: [], places: {});
  }
  final directory = Directory.systemTemp.createTempSync('upstream-');
  try {
    // The commits and the names of the files tell all of it, in a few seconds.
    final at = ['--git-dir', directory.path];
    _git([
      ...['clone', '--quiet', '--bare', '--filter=blob:none'],
      ...['--single-branch', url, directory.path],
    ]);
    if (Process.runSync('git', [...at, 'cat-file', '-e', pin]).exitCode != 0) {
      _git([...at, 'fetch', '--quiet', '--filter=blob:none', 'origin', pin]);
    }
    const format = '--format=%H%x09%cs%x09%s';
    final log = _git([
      ...at,
      'log',
      format,
      '$pin..$head',
      '--',
      ...upstream.used,
    ]);
    final names = _git([
      ...[...at, 'diff', '--name-only', '--no-renames'],
      ...['$pin...$head', '--', ...upstream.used],
    ]);
    final places = <String, int>{};
    for (final name in LineSplitter.split(names)) {
      final place = name.split('/').take(2).join('/');
      places[place] = (places[place] ?? 0) + 1;
    }
    return (
      pinned: _commit(_git([...at, 'log', '-1', format, pin])),
      commits: LineSplitter.split(log).map(_commit).toList(),
      places: places,
    );
  } finally {
    directory.deleteSync(recursive: true);
  }
}

Commit _commit(String line) {
  final [hash, date, ...title] = line.split('\t');
  return (hash: hash, date: date, title: title.join(' '));
}

/// The paths of the checkouts that the repository pins.
List<String> _checkouts() => [
  for (final line in LineSplitter.split(_git(['ls-files', '--stage'])))
    if (line.startsWith('160000 ')) line.split('\t').last,
];

/// The issue of [upstream] that was opened last, if any.
Issue? _latestIssue(Upstream upstream) {
  final issues = jsonDecode(
    _gh([
      ...['issue', 'list', '--state', 'all', '--limit', '1000'],
      ...['--label', _label, '--json', 'number,title,body,state,stateReason'],
    ]),
  );
  Issue? latest;
  for (final issue in issues as List) {
    if (issue
        case {
          'number': final int number,
          'title': final String title,
          'body': final String body,
          'state': final String state,
          'stateReason': final String? reason,
        }
        when title == upstream.title && number > (latest?.number ?? 0)) {
      latest = (
        number: number,
        body: body,
        open: state == 'OPEN',
        declined: reason == 'NOT_PLANNED',
      );
    }
  }
  return latest;
}

String _git(List<String> arguments) => _run('git', arguments).trim();

/// Runs `gh`, with [input] in a file where an argument is `-`.
String _gh(List<String> arguments, [String? input]) {
  final directory = Directory.systemTemp.createTempSync('upstream-issue-');
  try {
    final body = File('${directory.path}/body')..writeAsStringSync(input ?? '');
    return _run('gh', [
      for (final argument in arguments) argument == '-' ? body.path : argument,
    ]);
  } finally {
    directory.deleteSync(recursive: true);
  }
}

String _run(String executable, List<String> arguments) {
  final result = Process.runSync(executable, arguments);
  if (result.exitCode != 0) {
    throw ProcessException(executable, arguments, '${result.stderr}');
  }
  return result.stdout as String;
}
