/// Checks a change against its base. On a pull request also read the evidence
/// for its head commit. See bench/README.md for what needs human review.
library;

import 'dart:convert';
import 'dart:io';

void main(List<String> arguments) {
  if (arguments.isEmpty || arguments.length > 2) {
    stderr.writeln('Usage: dart tool/acceptance.dart <base> [pull-request.md]');
    exit(64);
  }
  final base = _git([
    'rev-parse',
    '--verify',
    '--end-of-options',
    '${arguments.first}^{commit}',
  ]).trim();
  final paths = _git([
    'diff',
    '--no-renames',
    '--numstat',
    '-z',
    base,
    '--',
    'src/',
    'pub/',
  ]).split('\x00')..removeLast();
  final errors = <String>[];
  final edits = <String>[];
  var production = false, removed = 0;
  for (final change in paths) {
    final [added, deleted, ...parts] = change.split('\t');
    final path = parts.join('\t');
    if (path.split('/') case ['pub', _, final directory, ...]) {
      if (directory != 'test' && path.endsWith('.dart')) production = true;
    } else if (path.startsWith('src/')) {
      if (added == '-' || path.startsWith('src/sdk/std/')) {
        if (FileSystemEntity.typeSync(path, followLinks: false) != .notFound) {
          errors.add('$path: cannot modify legacy binary or upstream sources.');
        }
      } else {
        removed += int.parse(deleted) - int.parse(added);
        if (added != '0') edits.add('$path (+$added -$deleted)');
      }
    }
  }
  final added = _git([
    'diff',
    '--no-renames',
    '--name-only',
    '--diff-filter=A',
    '-z',
    base,
    '--',
    'src/',
  ]).split('\x00')..removeLast();
  for (final path in added) {
    errors.add('$path: cannot add files to src/.');
  }
  if (edits.isNotEmpty) {
    if (!production || removed <= 0) {
      errors.add(
        'src/ edits must retire code replaced by pub/ in this change.',
      );
    }
    stdout.writeln(
      'Review every changed caller. Only approved direct API '
      'substitutions are allowed in src/:\n${edits.join('\n')}',
    );
  }
  if (production) {
    errors.addAll(_copies(base));
    final review = _review(arguments);
    if (review != null) {
      errors.addAll(benchmarkErrors(review.body, review.head));
    }
  }
  for (final message in errors) {
    stderr.writeln(message);
  }
  if (errors.isNotEmpty) exitCode = 1;
}

String _git(List<String> args) {
  final result = Process.runSync('git', args);
  if (result.exitCode != 0) throw StateError(result.stderr as String);
  return result.stdout as String;
}

/// Include unchanged sources. A copied file can leave the original in place.
Iterable<String> _copies(String base) sync* {
  final entries = _git([
    'diff',
    '--name-status',
    '-z',
    '--find-copies-harder',
    '--find-copies',
    '--diff-filter=CR',
    base,
    '--',
    'src/',
    'pub/',
  ]).split('\x00')..removeLast();
  for (var i = 0; i < entries.length; i += 3) {
    final from = entries[i + 1], to = entries[i + 2];
    if (from.startsWith('src/') &&
        to.startsWith('pub/') &&
        to.endsWith('.dart')) {
      yield '$to: Git detected a copy or move from $from. Design from the caller.';
    }
  }
}

({String body, String head})? _review(List<String> arguments) {
  if (arguments.length == 2) {
    return (
      body: File(arguments.last).readAsStringSync(),
      head: _git(['rev-parse', 'HEAD']).trim(),
    );
  }
  final env = Platform.environment;
  if (env['GITHUB_EVENT_NAME'] != 'pull_request') return null;
  final event = jsonDecode(File(env['GITHUB_EVENT_PATH']!).readAsStringSync());
  final pr = event['pull_request'];
  if (pr['draft'] == true) return null;
  return (body: pr['body'] ?? '', head: pr['head']['sha']);
}

const _hosts = {'macos-arm64', 'linux-arm64', 'linux-x64'};
const _retiredSsaFlags = {'--no-ssa', '--require-ssa', '--experimental-ssa'};
final _receipt = RegExp(
  r'^```dartc-benchmark[ \t]*\n([\s\S]*?)^```[ \t]*$',
  multiLine: true,
);
final _commit = RegExp(r'^[0-9a-f]{40}$');
final _digest = RegExp(r'^[0-9a-f]{64}$');

bool _positive(Object? value) => value is num && value.isFinite && value > 0;

/// Check every current comparison, including slower workloads on a host
/// that already has a faster result. A revision-only report is separate.
Iterable<String> benchmarkErrors(String body, String head) sync* {
  final missing = {..._hosts};
  final visible = body
      .replaceAll('\r\n', '\n')
      .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
  for (final match in _receipt.allMatches(visible)) {
    final Object? record;
    try {
      record = jsonDecode(match[1]!);
    } on FormatException {
      yield 'Invalid dartc-benchmark JSON.';
      continue;
    }
    if (record
        case {
          'before': final String before,
          'after': final String after,
          'target': final String host,
          'options': final List<Object?> options,
          'program': final String program,
        }
        when after == head && _hosts.contains(host)) {
      if (!_commit.hasMatch(before) ||
          before == head ||
          program.trim().isEmpty ||
          !options.every((o) => o is String) ||
          options.any(_retiredSsaFlags.contains)) {
        yield '$host: invalid benchmark revision, program or options.';
        continue;
      }
      if (record case {'microseconds': final Map<String, Object?> times}) {
        if (![
          'dartc',
          'c',
          'assembly',
          'control',
        ].every((key) => _positive(times[key]))) {
          yield '$host $program: expected positive dartc, C, assembly and control medians.';
        } else if ((times['dartc'] as num) > (times['c'] as num)) {
          yield '$host $program: slower than C. See #285.';
        }
      } else if (record case {'unchanged': [final String a, final String b]}) {
        if (a != b || !_digest.hasMatch(a)) {
          yield '$host $program: expected matching SHA-256 digests.';
        }
      } else {
        yield '$host $program: missing native comparison.';
      }
      missing.remove(host);
    }
  }
  if (missing.isNotEmpty) {
    yield 'Missing native evidence for $head on ${missing.join(', ')}. '
        'See bench/README.md#native-references.';
  }
}
