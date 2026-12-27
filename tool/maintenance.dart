/// Keeps the maintenance branches, `v<major>.<minor>`. A tag names all three
/// parts of a version, so no tag shares a name with a branch.
///
///     dart tool/maintenance.dart sync
///
/// Takes each merged fix where it still has to go, with a pull request there. A
/// fix of `main` goes to the lines its labels `backport <line>` name. A fix of a
/// line goes up, to the next newer line and from there on to `main`, except
/// where a label `skip <line>` or `skip main` says not to. A branch that does
/// not exist starts at the last release of its line. Running it again does
/// nothing more.
///
///     dart tool/maintenance.dart clean [--delete]
///
/// Deletes the branch of each line that is no longer maintained. A branch with
/// commits that no release holds stays and gets an issue. Without --delete it
/// only tells what it would do.
///
///     dart tool/maintenance.dart check <version>
///
/// Fails if the commit that is checked out, to be released as this version,
/// lacks a fix of an earlier line that no label skips with a reason. A line
/// `skip <line>: <reason>` in the pull request or a comment gives it.
///
/// All take the releases and their dates from GitHub with `gh`.
library;

import 'dart:convert';
import 'dart:io';

/// The days that a line is maintained after the first release of the next minor
/// version: before 1.0, and from 1.0 on.
const _daysBeforeOne = 28, _daysOfMinor = 56;

/// The months that the last line of a major version from 1.0 on is maintained
/// after the first release of the next major version.
const _monthsOfMajor = 6;

/// The minor versions that a maintenance branch is for.
typedef Line = ({int major, int minor});

/// A release: its tag and when it was made.
typedef Release = ({String tag, Line line, int patch, DateTime date});

final _tag = RegExp(r'^v(\d+)\.(\d+)\.(\d+)$');
final _branch = RegExp(r'^v(\d+)\.(\d+)$');

/// The release that [tag] names, or null for any other tag, such as that of a
/// prerelease or of a nightly build.
Release? release(String tag, DateTime date) {
  final match = _tag.firstMatch(tag);
  if (match == null) return null;
  final [major, minor, patch] = [
    for (var i = 1; i <= 3; i++) int.parse(match[i]!),
  ];
  return (
    tag: tag,
    line: (major: major, minor: minor),
    patch: patch,
    date: date,
  );
}

/// The line that [branch] maintains, or null if it is no maintenance branch.
Line? lineOf(String branch) {
  final match = _branch.firstMatch(branch);
  if (match == null) return null;
  return (major: int.parse(match[1]!), minor: int.parse(match[2]!));
}

int _compare(Line a, Line b) =>
    a.major != b.major ? a.major - b.major : a.minor - b.minor;

/// The last release of [line], or null if it has none.
Release? lastOf(Line line, List<Release> releases) {
  Release? last;
  for (final r in releases) {
    if (r.line == line && (last == null || r.patch > last.patch)) last = r;
  }
  return last;
}

/// The day on which [line] stops being maintained, or null while no later minor
/// version is released.
DateTime? endOf(Line line, List<Release> releases) {
  Release? next;
  for (final r in releases) {
    if (_compare(r.line, line) <= 0) continue;
    if (next == null || r.date.isBefore(next.date)) next = r;
  }
  if (next == null) return null;
  // The line that the next major version follows is the last of its own.
  final lastOfMajor = !releases.any(
    (r) => r.line.major == line.major && r.line.minor > line.minor,
  );
  if (line.major > 0 && lastOfMajor) {
    return next.date.copyWith(month: next.date.month + _monthsOfMajor);
  }
  final days = line.major == 0 ? _daysBeforeOne : _daysOfMinor;
  return next.date.add(Duration(days: days));
}

String _run(String command, List<String> arguments) {
  final result = Process.runSync(command, arguments);
  if (result.exitCode != 0) {
    throw ProcessException(
      command,
      arguments,
      '${result.stderr}',
      result.exitCode,
    );
  }
  return '${result.stdout}'.trim();
}

List<Release> _releases() {
  // The date of publication, which that of a tag or of its commit need not be.
  final published = _run('gh', [
    ...['api', '--paginate', 'repos/{owner}/{repo}/releases?per_page=100'],
    ...[
      '--jq',
      '.[] | select(.draft | not) | "\\(.tag_name) \\(.published_at)"',
    ],
  ]);
  return [
    for (final line in published.split('\n'))
      if (line.split(' ') case [final tag, final date])
        ?release(tag, DateTime.parse(date)),
  ];
}

/// The maintenance branches of origin.
List<String> _branches() {
  final refs = _run('git', ['ls-remote', '--heads', 'origin']);
  return [
    for (final line in refs.split('\n'))
      if (line.split('refs/heads/') case [_, final name])
        if (lineOf(name) != null) name,
  ];
}

String _day(DateTime date) => date.toIso8601String().substring(0, 10);

void _clean({required bool delete}) {
  final releases = _releases();
  final now = DateTime.now().toUtc();
  final branches = _branches();
  if (branches.isEmpty) print('There is no maintenance branch.');
  for (final branch in branches) {
    final end = endOf(lineOf(branch)!, releases);
    if (end == null || now.isBefore(end)) {
      final until = end == null ? '' : ' until ${_day(end)}';
      print('$branch is maintained$until.');
      continue;
    }
    _run('git', ['fetch', '-q', 'origin', 'refs/heads/$branch']);
    final head = _run('git', ['rev-parse', 'FETCH_HEAD']);
    // A tag whose release failed holds nothing for anyone.
    final tags = _run('git', ['tag', '--contains', head]).split('\n');
    if (!releases.any((r) => tags.contains(r.tag))) {
      print('$branch ended on ${_day(end)} with commits in no release.');
      if (delete) _tellUnreleased(branch, head, end);
    } else {
      print('$branch ended on ${_day(end)}. Deleting it at $head.');
      if (delete) {
        // Fails if the branch has moved since it was read.
        _run('git', [
          'push',
          '--force-with-lease=refs/heads/$branch:$head',
          'origin',
          ':refs/heads/$branch',
        ]);
      }
    }
  }
}

void _tellUnreleased(String branch, String head, DateTime end) {
  final title = '$branch has commits in no release';
  final open = _run('gh', [
    ...['issue', 'list', '--search', 'in:title "$title"'],
    ...['--json', 'number', '--jq', '.[0].number'],
  ]);
  if (open.isNotEmpty) return;
  _run('gh', [
    ...['issue', 'create', '--title', title, '--body'],
    '$branch stopped being maintained on ${_day(end)}, and its head $head is '
        'in no release. Release it or delete the branch.',
  ]);
}

/// Where a fix of [from] goes next: the oldest newer line that has a branch or
/// is maintained beside `main`, else `main`, leaving out those [skipped]; null
/// if nowhere.
String? nextOf(
  Line from,
  List<Release> releases, {
  required Set<Line> branches,
  required Set<String> skipped,
  required DateTime now,
}) {
  final lines = {for (final r in releases) r.line, ...branches}.toList()
    ..sort(_compare);
  for (final line in lines) {
    if (_compare(line, from) <= 0 || skipped.contains(_name(line))) continue;
    // Without a branch, the latest line is what main holds.
    final end = endOf(line, releases);
    if (end == null ? branches.contains(line) : now.isBefore(end)) {
      return _name(line);
    }
  }
  return skipped.contains('main') ? null : 'main';
}

/// Whether a pull request that changes [files] is no fix to take further: it
/// prepares a release, or only changes the workflows.
bool upkeep(List<String> files) =>
    files.contains('CHANGELOG.md') ||
    files.every((file) => file.startsWith('.github/'));

String _name(Line line) => '${line.major}.${line.minor}';

String _branchOf(String target) => target == 'main' ? target : 'v$target';

/// The pull request that a fix started with, from the branch that carries it.
final _carrier = RegExp(r'^forward/(?:\d+\.\d+|main)-(\d+)$');

/// What is read of a pull request.
typedef Pull = ({
  int number,
  String base,
  String head,
  String state,
  String? commit,
  Set<String> labels,
});

const _fields = 'number,baseRefName,headRefName,state,mergeCommit,labels';

Pull _pullOf(Map<String, dynamic> json) => (
  number: json['number'] as int,
  base: json['baseRefName'] as String,
  head: json['headRefName'] as String,
  state: json['state'] as String,
  commit: (json['mergeCommit'] as Map?)?['oid'] as String?,
  labels: {
    for (final label in json['labels'] as List)
      (label as Map)['name'] as String,
  },
);

List<Pull> _pulls(List<String> filter) => [
  for (final json in jsonDecode(
    _run('gh', [
      ...['pr', 'list', ...filter, '--limit', '1000000'],
      ...['--json', _fields],
    ]),
  ) as List)
    _pullOf(json as Map<String, dynamic>),
];

Map<String, dynamic> _view(int pull, String fields) =>
    jsonDecode(_run('gh', ['pr', 'view', '$pull', '--json', fields]))
        as Map<String, dynamic>;

/// The pull request from the branch [head], or null if there is none.
Pull? _from(String head) =>
    _pulls(['--head', head, '--state', 'all']).firstOrNull;

/// The pull requests that took the fix of [origin] further, those of [releases]
/// and [more] being the lines it can have been taken to.
List<Pull> _carriers(int origin, List<Release> releases, [Line? more]) => [
  for (final target in {
    for (final r in releases) _name(r.line),
    if (more != null) _name(more),
    'main',
  })
    ?_from('forward/$target-$origin'),
];

/// The targets that the labels of a pull request skip.
Set<String> _skips(Set<String> labels) => {
  for (final label in labels)
    if (label.startsWith('skip ')) label.substring(5),
};

/// Says [body] on a pull request, once.
void _comment(int pull, String body) {
  print('#$pull: $body');
  final said = _view(pull, 'comments')['comments'] as List;
  if (said.any((c) => (c as Map)['body'] == body)) return;
  _run('gh', ['pr', 'comment', '$pull', '--body', body]);
}

void _sync() {
  final releases = _releases();
  final now = DateTime.now().toUtc();
  final labels = _run('gh', [
    ...['label', 'list', '--search', 'backport', '--limit', '100'],
    ...['--json', 'name', '--jq', '.[].name'],
  ]);
  for (final label in labels.split('\n')) {
    if (!label.startsWith('backport ')) continue;
    final line = lineOf('v${label.substring(9)}');
    if (line == null) continue;
    for (final pull in _pulls([
      ...['--state', 'merged', '--base', 'main', '--label', label],
    ])) {
      // What came up from a line is not taken back down.
      if (_carrier.hasMatch(pull.head)) continue;
      _trying(pull, () => _backport(pull, line, releases, now));
    }
  }
  // The branch of a line may be gone while a fix of it has still to go up.
  final lines = {
    for (final r in releases) r.line,
    for (final branch in _branches()) lineOf(branch)!,
  };
  for (final line in lines) {
    final base = 'v${_name(line)}';
    for (final pull in _pulls(['--state', 'merged', '--base', base])) {
      _trying(pull, () => _forward(pull, line, releases, now));
    }
  }
}

/// Does [step] for [pull]. One that fails holds up no other, and the next run
/// tries it again.
void _trying(Pull pull, void Function() step) {
  try {
    step();
  } on ProcessException catch (error) {
    stderr.writeln('#${pull.number}: $error');
    exitCode = 1;
  }
}

/// Starts CI on [head] unless its last commit has a run: a pull request that
/// this token opens starts none by itself.
void _start(String head) {
  _run('git', ['fetch', '-q', 'origin', 'refs/heads/$head']);
  final commit = _run('git', ['rev-parse', 'FETCH_HEAD']);
  final ran = _run('gh', [
    ...['run', 'list', '--workflow', 'ci.yml', '--commit', commit],
    ...['--json', 'databaseId', '--jq', '.[0].databaseId'],
  ]).isNotEmpty;
  if (!ran) _run('gh', ['workflow', 'run', 'ci.yml', '--ref', head]);
}

void _backport(Pull pull, Line line, List<Release> releases, DateTime now) {
  final name = _name(line);
  final head = 'backport/$name-${pull.number}';
  final there = _from(head);
  if (there != null) return there.state == 'OPEN' ? _start(head) : null;
  final end = endOf(line, releases);
  if (lastOf(line, releases) == null) {
    return _comment(
      pull.number,
      'Not backported: there is no release of $name.',
    );
  }
  if (end != null && !now.isBefore(end)) {
    return _comment(
      pull.number,
      'Not backported: $name stopped being maintained on ${_day(end)}.',
    );
  }
  _carry(pull, pull.number, name, head, releases, 'Backport');
}

/// Takes the fix that [pull] merged into the branch of [line] further up.
void _forward(Pull pull, Line line, List<Release> releases, DateTime now) {
  // What came down from main is there already.
  if (pull.head.startsWith('backport/')) return;
  final carried = _carrier.firstMatch(pull.head);
  final origin = carried == null ? pull.number : int.parse(carried[1]!);
  final skipped = _skips(pull.labels);
  if (origin != pull.number) {
    // What any pull request on the way here skips stays skipped.
    for (final p in [
      _pullOf(_view(origin, _fields)),
      ..._carriers(origin, releases, line),
    ]) {
      skipped.addAll(_skips(p.labels));
    }
  } else {
    final files = _view(origin, 'files')['files'] as List;
    if (upkeep([for (final f in files) (f as Map)['path'] as String])) return;
  }
  final branches = {for (final b in _branches()) lineOf(b)!};
  while (true) {
    final target = nextOf(
      line,
      releases,
      branches: branches,
      skipped: skipped,
      now: now,
    );
    if (target == null) return;
    final head = 'forward/$target-$origin';
    final there = _from(head);
    if (there == null) {
      return _carry(pull, origin, target, head, releases, 'Forward port');
    }
    if (there.state == 'OPEN') _start(head);
    // Closing that one with a skip label sends the fix on past its target.
    skipped.addAll(_skips(there.labels));
    if (there.state != 'CLOSED' || !skipped.contains(target)) return;
  }
}

/// Picks what [pull] merged onto [target] as the branch [head], opens its pull
/// request and starts CI on it.
void _carry(
  Pull pull,
  int origin,
  String target,
  String head,
  List<Release> releases,
  String kind,
) {
  final base = _branchOf(target);
  if (_run('git', ['ls-remote', '--heads', 'origin', head]).isEmpty) {
    try {
      if (target != 'main' && !_branches().contains(base)) {
        final last = lastOf(lineOf(base)!, releases)!;
        _run('git', [
          'push',
          'origin',
          '${last.tag}^{commit}:refs/heads/$base',
        ]);
      }
      _run('git', ['fetch', '-q', 'origin', 'refs/heads/$base']);
      // What `dart pub get` rewrote does not matter.
      _run('git', ['checkout', '-q', '-f', '-B', head, 'FETCH_HEAD']);
      _run('git', ['cherry-pick', '-x', pull.commit!]);
      _run('git', ['push', 'origin', head]);
    } on ProcessException catch (error) {
      Process.runSync('git', ['cherry-pick', '--abort']);
      print(error.message);
      return _comment(
        pull.number,
        'Could not pick ${pull.commit} onto $base. Pick it by hand, in a pull '
        'request from a branch named $head.',
      );
    }
  }
  // The workflows of a tag may be older than those that release the branch.
  _run('git', ['fetch', '-q', 'origin', 'refs/heads/$base']);
  final stale = Process.runSync('git', [
    ...['diff', '--quiet', 'origin/main', 'FETCH_HEAD', '--', '.github'],
  ]).exitCode;
  final note = stale == 0
      ? ''
      : '\n\nThe workflows of $base differ from those of main. Bring .github '
            'from main before its next release.';
  final title = _view(origin, 'title')['title'] as String;
  _run('gh', [
    ...['pr', 'create', '--base', base, '--head', head],
    ...['--title', '$title [$base]', '--body', '$kind of #$origin.$note'],
  ]);
  _start(head);
}

bool _holds(String? commit) =>
    commit != null &&
    Process.runSync('git', [
          ...['merge-base', '--is-ancestor', commit, 'HEAD'],
        ]).exitCode ==
        0;

/// Whether the pull request or a comment on it says why [target] is skipped.
bool _reasoned(int pull, String target) {
  final view = _view(pull, 'body,comments');
  final reason = RegExp(
    '^skip ${RegExp.escape(target)}: *\\S',
    multiLine: true,
  );
  return reason.hasMatch(view['body'] as String) ||
      (view['comments'] as List).any(
        (c) => reason.hasMatch((c as Map)['body'] as String),
      );
}

void _check(String version) {
  final releases = _releases();
  final released = release('v${version.split('-').first}', DateTime.now());
  if (released == null) {
    stderr.writeln('$version is no version.');
    exit(64);
  }
  final line = released.line;
  final onMain = Process.runSync('git', [
    ...['merge-base', '--is-ancestor', 'HEAD', 'origin/main'],
  ]).exitCode;
  // The names under which a label can skip this release.
  final here = {_name(line), if (onMain == 0) 'main'};
  final missing = <String>[];
  final older = {
    for (final r in releases)
      if (_compare(r.line, line) < 0) r.line,
  };
  for (final from in older) {
    final base = 'v${_name(from)}';
    for (final pull in _pulls(['--state', 'merged', '--base', base])) {
      if (pull.head.startsWith('backport/') || _carrier.hasMatch(pull.head)) {
        continue;
      }
      final files = _view(pull.number, 'files')['files'] as List;
      if (upkeep([for (final f in files) (f as Map)['path'] as String])) {
        continue;
      }
      if (_holds(pull.commit)) continue;
      final carriers = _carriers(pull.number, releases, line);
      if (carriers.any((c) => _holds(c.commit))) continue;
      final said = [pull, ...carriers];
      final skipping = [
        for (final p in said)
          if (_skips(p.labels).any(here.contains)) p,
      ];
      if (skipping.isNotEmpty &&
          said.any((p) => here.any((t) => _reasoned(p.number, t)))) {
        continue;
      }
      missing.add(
        '#${pull.number} of $base'
        '${skipping.isEmpty ? '' : ' is skipped without a reason'}',
      );
    }
  }
  if (missing.isEmpty) return print('$version lacks no earlier fix.');
  stderr.writeln('$version lacks: ${missing.join(', ')}.');
  exit(1);
}

void main(List<String> arguments) {
  switch (arguments) {
    case ['sync']:
      _sync();
    case ['clean']:
      _clean(delete: false);
    case ['clean', '--delete']:
      _clean(delete: true);
    case ['check', final version]:
      _check(version);
    default:
      stderr.writeln(
        'usage: dart tool/maintenance.dart sync | clean [--delete] | '
        'check <version>',
      );
      exit(64);
  }
}
