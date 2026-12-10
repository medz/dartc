import 'dart:convert';
import 'dart:io';

import '../test/support/citations.dart';

const _usage = '''
Usage: dart tool/ci.dart <job>

Runs a CI job on this machine, as the workflows in .github/workflows do. Every
job but evidence first resolves the pinned workspace.

  prepare            only the pinned workspace
  rules              analysis, formatting, code rules, harness and package tests
  smoke              the native smoke cases this host can run
  full               every test on this host, with extended SSA properties
  evidence <event>   the compiler evidence in a pull request event's description''';

const _sdk = (
  version: '3.14.0',
  revision: 'fa8c1270c374c1346931583a17c3b7f278d3822d',
);

Future<void> main(List<String> arguments) async {
  switch (arguments) {
    case ['prepare']:
      await _prepare();
    case ['rules']:
      await _prepare();
      await _test([
        'test/code_rules_test.dart',
        'test/support',
        'test/driver/ssa_verification_test.dart',
      ]);
      for (final package in Directory('pub').listSync()..sort(_byPath)) {
        if (Directory('${package.path}/test').existsSync()) {
          await _test([], directory: package.path);
        }
      }
    case ['smoke']:
      await _prepare();
      if (Platform.isMacOS) await _fixtures();
      await _test(['--tags=smoke', '--concurrency=2'], environment: _verify);
    case ['full']:
      await _prepare();
      if (Platform.isMacOS) await _fixtures();
      await _test(
        [],
        environment: {..._verify, 'DARTC_SSA_EXTENDED': '1'},
        strict: false,
      );
    case ['evidence', final event]:
      _evidence(File(event));
    default:
      stderr.writeln(_usage);
      exit(64);
  }
}

const _verify = {'DARTC_VERIFY_SSA': '1'};

int _byPath(FileSystemEntity a, FileSystemEntity b) => a.path.compareTo(b.path);

/// Resolves the locked workspace with the patched analyzer on the pinned SDK.
Future<void> _prepare() async {
  final sdk = File(Platform.resolvedExecutable).parent.parent.path;
  final version = File('$sdk/version').readAsStringSync().trim();
  final revision = File('$sdk/revision').readAsStringSync().trim();
  if ((version: version, revision: revision) != _sdk) {
    _fail('Expected Dart ${_sdk.version} (${_sdk.revision}), not $version.');
  }
  // The analyzer patch writes the overrides again after the locked resolve.
  final overrides = File('pubspec_overrides.yaml');
  if (overrides.existsSync()) overrides.deleteSync();
  File('tool/ci-dependencies.lock').copySync('pubspec.lock');
  await _run('dart', ['pub', 'get', '--enforce-lockfile']);
  await _run('dart', ['run', 'patchwork', 'apply', 'analyzer', '--no-pub-get']);
  await _run('dart', ['pub', 'get']);
}

/// Builds the native fixtures that the macOS driver tests read.
Future<void> _fixtures() =>
    _run('dart', ['run', 'test/support/compiler.dart'], environment: _verify);

/// Runs `dart test` with [arguments]. When [strict], it also fails unless
/// tests ran and none was skipped, since a skipped check proves nothing.
Future<void> _test(
  List<String> arguments, {
  String? directory,
  Map<String, String> environment = const {},
  bool strict = true,
}) async {
  final report = File(
    '${Directory.systemTemp.createTempSync('dartc-ci-').path}/tests.jsonl',
  );
  await _run(
    'dart',
    [
      'test',
      '--reporter=expanded',
      '--file-reporter=json:${report.path}',
      ...arguments,
    ],
    directory: directory,
    environment: environment,
  );
  final done = [
    for (final line in report.readAsLinesSync())
      if (jsonDecode(line) case {
        'type': 'testDone',
        'hidden': false,
        'skipped': final bool skipped,
      })
        skipped,
  ];
  final skipped = done.where((skipped) => skipped).length;
  if (strict && (done.isEmpty || skipped > 0)) {
    _fail(
      'Expected tests to run and none to be skipped: ${done.length} ran, '
      '$skipped skipped.',
    );
  }
}

Future<void> _run(
  String executable,
  List<String> arguments, {
  String? directory,
  Map<String, String> environment = const {},
}) async {
  stdout.writeln('> $executable ${arguments.join(' ')}');
  final process = await Process.start(
    executable,
    arguments,
    workingDirectory: directory,
    environment: environment,
    mode: ProcessStartMode.inheritStdio,
  );
  if (await process.exitCode != 0) _fail('Failed: $executable $arguments');
}

final _benchmark = RegExp(
  r'^```dartc-benchmark[ \t]*\n(.*?)^```[ \t]*$',
  multiLine: true,
  dotAll: true,
);
final _performance = RegExp(r'^perf(?:\([^\n()]+\))?!?:');
final _commit = RegExp(r'^[0-9a-f]{40}$');

/// Checks the pull request description in [event] as AGENTS.md asks.
void _evidence(File event) {
  final request =
      (jsonDecode(event.readAsStringSync()) as Map)['pull_request'] as Map;
  final title = request['title'] as String;
  final body = request['body'] as String? ?? '';
  final problems = [
    ..._benchmarks(title, body),
    ...Citations.pinned().check(body, 'PR description'),
  ];
  if (problems.isNotEmpty) _fail(problems.join('\n'));
  stdout.writeln('Verified the pull request compiler evidence.');
}

Iterable<String> _benchmarks(String title, String body) sync* {
  final blocks = [for (final match in _benchmark.allMatches(body)) match[1]!];
  if ((_performance.hasMatch(title) || body.contains('```dartc-benchmark')) &&
      blocks.isEmpty) {
    yield 'PR description: add a fenced dartc-benchmark JSON block';
  }
  for (final block in blocks) {
    final Object? evidence;
    try {
      evidence = jsonDecode(block);
    } on FormatException {
      yield 'PR description: dartc-benchmark must contain valid JSON';
      continue;
    }
    if (evidence is! Map) {
      yield 'PR description: dartc-benchmark must be a JSON object';
      continue;
    }
    for (final name in ['before', 'after']) {
      final revision = evidence[name];
      if (revision is! String || !_commit.hasMatch(revision)) {
        yield 'PR description: dartc-benchmark needs the full $name revision';
      }
    }
    final target = evidence['target'];
    if (target is! String || target.trim().isEmpty) {
      yield 'PR description: dartc-benchmark needs one common target';
    }
    final options = evidence['options'];
    if (options is! List || options.any((option) => option is! String)) {
      yield 'PR description: dartc-benchmark needs a common options array, '
          '[] for defaults';
    }
  }
}

Never _fail(String message) {
  stderr.writeln(message);
  exit(1);
}
