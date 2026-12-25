/// Runs the tests of the standard libraries that the Dart SDK has, and reports
/// what dartc fails and why. `CONTRIBUTING.md` says how to judge a failure.
///
/// It takes the tests of the latest stable release. Without the names of tests
/// it runs those that changed since the results it was given, and those of the
/// libraries that dartc changed since then.
library;

import 'dart:io';

import 'sdk_tests/programs.dart';
import 'sdk_tests/results.dart';
import 'sdk_tests/upstream.dart';

const _usage = '''
Usage: dart run tool/sdk_tests.dart [options] [<test>...]

--results=<file>  The results so far, which are updated.
                  (defaults to .dart_tool/sdk_tests.json)
--all             Run all tests.''';

Future<void> main(List<String> arguments) async {
  var path = '.dart_tool/sdk_tests.json', all = false;
  final names = <String>[];
  for (final argument in arguments) {
    switch (argument.split('=')) {
      case ['--results', final value]:
        path = value;
      case ['--all']:
        all = true;
      case [final name] when !name.startsWith('-'):
        names.add(name);
      default:
        stderr.writeln(_usage);
        exit(64);
    }
  }
  final file = File(path);
  final before = Results.read(file);
  final checkout = Checkout(
    '${Directory.current.resolveSymbolicLinksSync()}/.dart_tool/sdk_tests',
    latestRelease(),
  )..fetch();
  final tests = checkout.tests();
  final judgments = Judgment.read();
  final chosen = names.isNotEmpty
      ? _named(tests, names)
      : all || before == null
      ? tests
      : _changed(tests, before);
  stderr.writeln('Running ${chosen.length} of ${tests.length} tests.');
  final ran = await _run(checkout, chosen, judgments);
  final results = Results(
    release: checkout.release,
    commit: checkout.commit,
    // The rest still waits for what changed since then.
    dartc: names.isNotEmpty && before != null
        ? before.dartc
        : _git(['rev-parse', 'HEAD']).trim(),
    tests: {
      for (final test in tests)
        test.name: ?ran[test.name] ?? before?.tests[test.name],
    },
  );
  results.write(file);
  print(report(results, judgments));
  if (unjudged(results, judgments).isNotEmpty) exitCode = 1;
}

/// The tests in [names], where the name of a directory or of a file with
/// several tests stands for all in it.
List<UpstreamTest> _named(List<UpstreamTest> tests, List<String> names) {
  for (final name in names) {
    if (!tests.any((test) => '${test.name}/'.startsWith('$name/'))) {
      stderr.writeln('No test is called $name.');
      exit(64);
    }
  }
  return [
    for (final test in tests)
      if (names.any((name) => '${test.name}/'.startsWith('$name/'))) test,
  ];
}

/// The tests that differ from those in [before], and those of the libraries
/// that dartc changed since.
List<UpstreamTest> _changed(List<UpstreamTest> tests, Results before) {
  const root = 'pub/dartc_libraries/lib/';
  final changed = {
    for (final path in _git([
      'diff',
      '--name-only',
      before.dartc,
      'HEAD',
      '--',
      root,
    ]).split('\n'))
      if (path.isNotEmpty) _areaOf(path.substring(root.length)),
  };
  return [
    for (final test in tests)
      if (before.tests[test.name]?.digest != test.digest ||
          changed.any((area) => test.name.startsWith('$area/')))
        test,
  ];
}

/// Where the tests of the library that the file at [path] is part of are. What
/// several libraries share is left to those of dart:core.
String _areaOf(String path) => switch (path.split('/').first) {
  final name && ('async' || 'collection' || 'convert' || 'isolate') =>
    'lib/$name',
  final name && ('math' || 'typed_data') => 'lib/$name',
  'changes' || 'compression' || 'digests.dart' => 'standalone',
  'io' || 'system' || 'tls' => 'standalone',
  'event_loop.dart' => 'lib/async',
  'mailbox.dart' || 'mailbox_lives.dart' || 'threads.dart' => 'lib/isolate',
  _ => 'corelib',
};

/// The results of [tests]. One that fails without a verdict also runs with the
/// official `dart`.
Future<Map<String, TestResult>> _run(
  Checkout checkout,
  List<UpstreamTest> tests,
  Map<String, Judgment> judgments,
) async {
  bool judged(UpstreamTest test, String failure) =>
      judgments[test.name]?.covers((
        digest: test.digest,
        outcome: Outcome.fail,
        failure: failure,
      )) ??
      false;
  final failures = await runTests(checkout, [
    for (final test in tests)
      if (test.skip == null) test,
  ], judged);
  final results = <String, TestResult>{};
  for (final test in tests) {
    final failure = test.skip ?? failures[test.name];
    final outcome = switch (failure) {
      _ when test.skip != null => Outcome.skip,
      null => Outcome.pass,
      _ when judged(test, failure) => Outcome.fail,
      _ when await officialPasses(checkout, test) => Outcome.fail,
      _ => Outcome.official,
    };
    results[test.name] = (
      digest: test.digest,
      outcome: outcome,
      failure: failure,
    );
  }
  return results;
}

String _git(List<String> arguments) {
  final result = Process.runSync('git', arguments);
  if (result.exitCode != 0) throw StateError('git failed: ${result.stderr}');
  return result.stdout as String;
}
