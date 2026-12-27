/// Keeps the maintenance branches, `v<major>.<minor>`. A tag names all three
/// parts of a version, so no tag shares a name with a branch.
///
///     dart tool/maintenance.dart clean [--delete]
///
/// Deletes the branch of each line that is no longer maintained. A branch with
/// commits that no release holds stays and gets an issue. Without --delete it
/// only tells what it would do.
///
///     dart tool/maintenance.dart backport <pull request> <commit> <line>...
///
/// Picks the merged commit of a pull request onto the branch of each line, and
/// opens a pull request there. A branch that does not exist starts at the last
/// release of its line.
///
/// Both take the releases and their dates from GitHub with `gh`.
library;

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

void _comment(String pull, String body) {
  print(body);
  _run('gh', ['pr', 'comment', pull, '--body', body]);
}

void _backport(String pull, String commit, Line line) {
  final name = '${line.major}.${line.minor}';
  final base = 'v$name';
  final releases = _releases();
  final last = lastOf(line, releases);
  if (last == null) {
    return _comment(pull, 'Not backported: there is no release of $name.');
  }
  final end = endOf(line, releases);
  if (end != null && !DateTime.now().toUtc().isBefore(end)) {
    return _comment(
      pull,
      'Not backported: $name stopped being maintained on ${_day(end)}.',
    );
  }
  // A run that stopped half way left some of what follows done.
  final head = 'backport/$name-$pull';
  var pushed = _run('git', ['ls-remote', '--heads', 'origin', head]).isNotEmpty;
  final opened = _run('gh', [
    ...['pr', 'list', '--head', head, '--state', 'all'],
    ...['--json', 'number', '--jq', '.[0].number'],
  ]).isNotEmpty;
  if (!opened) {
    if (!pushed) pushed = _pick(pull, commit, last, base, head);
    if (!pushed) return;
  }
  // A pull request that was merged or closed leaves no branch to test.
  if (pushed) _openBackport(pull, base, head, opened: opened);
}

/// Pushes [head], the branch of [base] with [commit] picked onto it, and tells
/// whether that worked.
bool _pick(String pull, String commit, Release last, String base, String head) {
  try {
    if (!_branches().contains(base)) {
      _run('git', ['push', 'origin', '${last.tag}^{commit}:refs/heads/$base']);
    }
    _run('git', ['fetch', '-q', 'origin', 'refs/heads/$base']);
    // What `dart pub get` rewrote does not matter.
    _run('git', ['checkout', '-q', '-f', '-B', head, 'FETCH_HEAD']);
    _run('git', ['cherry-pick', '-x', commit]);
    _run('git', ['push', 'origin', head]);
    return true;
  } on ProcessException catch (error) {
    Process.runSync('git', ['cherry-pick', '--abort']);
    _comment(
      pull,
      'Not backported to $base. Pick $commit by hand.\n\n'
      '```\n${error.message}\n```',
    );
    return false;
  }
}

/// Opens the pull request of [head] unless it is [opened], and starts CI on it
/// unless its last commit has a run.
void _openBackport(
  String pull,
  String base,
  String head, {
  required bool opened,
}) {
  try {
    if (!opened) {
      // The workflows of a tag may be older than those that release the branch.
      _run('git', ['fetch', '-q', 'origin', 'refs/heads/$base']);
      final stale = Process.runSync('git', [
        ...['diff', '--quiet', 'origin/main', 'FETCH_HEAD', '--', '.github'],
      ]).exitCode;
      final note = stale == 0
          ? ''
          : '\n\nThe workflows of $base differ from those of main. Bring '
                '.github from main before its next release.';
      final title = _run('gh', [
        ...['pr', 'view', pull, '--json', 'title', '--jq', '.title'],
      ]);
      _run('gh', [
        ...['pr', 'create', '--base', base, '--head', head],
        ...['--title', '$title [$base]', '--body', 'Backport of #$pull.$note'],
      ]);
    }
    _run('git', ['fetch', '-q', 'origin', head]);
    final commit = _run('git', ['rev-parse', 'FETCH_HEAD']);
    final ran = _run('gh', [
      ...['run', 'list', '--workflow', 'ci.yml', '--commit', commit],
      ...['--json', 'databaseId', '--jq', '.[0].databaseId'],
    ]).isNotEmpty;
    // A pull request that this token opens starts no run by itself.
    if (!ran) _run('gh', ['workflow', 'run', 'ci.yml', '--ref', head]);
  } on ProcessException catch (error) {
    _comment(
      pull,
      'The branch $head is pushed, but opening its pull request to $base or '
      'starting CI failed. Running the Maintenance job again finishes it.\n\n'
      '```\n${error.message}\n```',
    );
  }
}

void main(List<String> arguments) {
  switch (arguments) {
    case ['clean']:
      _clean(delete: false);
    case ['clean', '--delete']:
      _clean(delete: true);
    case ['backport', final pull, final commit, ...final lines]:
      for (final text in lines) {
        final line = lineOf('v$text');
        if (line != null) _backport(pull, commit, line);
      }
    default:
      stderr.writeln(
        'usage: dart tool/maintenance.dart clean [--delete] | '
        'backport <pull request> <commit> <line>...',
      );
      exit(64);
  }
}
