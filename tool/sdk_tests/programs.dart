/// Builds and runs the tests of the Dart SDK.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_command/dartc_command.dart';
import 'package:dartc_sources/dartc_sources.dart';

import 'upstream.dart';

/// Runs [tests] in several isolates and gives why each failed, or null for one
/// that passed. A test that fails among others, and not in a way that is
/// [judged], gets a second run by itself.
Future<Map<String, String?>> runTests(
  Checkout checkout,
  List<UpstreamTest> tests,
  bool Function(UpstreamTest test, String failure) judged,
) async {
  final (:root, :packages) = (root: checkout.root, packages: checkout.packages);
  final workers = min(Platform.numberOfProcessors, 4);
  final parts = await Future.wait([
    for (var worker = 0; worker < workers; worker++)
      _part(root, packages, [
        for (var i = worker; i < tests.length; i += workers) tests[i],
      ]),
  ]);
  final results = {for (final part in parts) ...part};
  final failed = [
    for (final test in tests)
      if (results[test.name] case final failure? when !judged(test, failure))
        test,
  ];
  stderr.writeln('Running ${failed.length} of them again.');
  return {...results, ...await _part(root, packages, failed)};
}

Future<Map<String, String?>> _part(
  String root,
  String packages,
  List<UpstreamTest> tests,
) => Isolate.run(() async {
  final compiler = _Compiler(packages);
  final results = <String, String?>{};
  for (final test in tests) {
    results[test.name] = await _inDirectory(
      (directory) async => _outcome(
        test,
        root,
        directory,
        await compiler.build(test, '$directory/program.exe'),
      ),
    );
  }
  return results;
});

/// Whether the official `dart` passes [test] on this host.
Future<bool> officialPasses(Checkout checkout, UpstreamTest test) async =>
    await _inDirectory((directory) async {
      final program = '$directory/program.exe';
      final build = await Process.run(Platform.resolvedExecutable, [
        'compile',
        'exe',
        for (final MapEntry(:key, :value) in test.environment.entries)
          '-D$key=$value',
        '--packages=${checkout.packages}',
        '-o',
        program,
        test.path,
      ]);
      return _outcome(
        test,
        checkout.root,
        directory,
        build.exitCode == 0 ? null : 'refused: ${build.stdout}',
      );
    }) ==
    null;

Future<T> _inDirectory<T>(Future<T> Function(String) action) async {
  final directory = Directory.systemTemp.createTempSync('sdk-test-');
  try {
    return await action(directory.path);
  } finally {
    directory.deleteSync(recursive: true);
  }
}

/// Shares what was analyzed among tests with the same definitions.
final class _Compiler(final String packages) {
  final _libraries = StandardLibraries.read(Directory.current.uri);
  Sources? _sources;
  String? _environment;

  /// Writes [test] to [output], or tells why it cannot.
  Future<String?> build(UpstreamTest test, String output) async {
    final environment = jsonEncode(test.environment);
    if (environment != _environment) _sources = null;
    _environment = environment;
    final sources = _sources ??= Sources(
      test.path,
      _libraries,
      packages: packages,
      declared: test.environment,
    );
    try {
      final built = await buildExecutable(
        test.path,
        _libraries,
        CompileOptions(target: hostTarget!, environment: test.environment),
        program: await sources.load(test.path),
      );
      writeProgram(built.bytes, output);
      return null;
    } on CompileFailure catch (failure) {
      return 'refused: ${failure.problems.first.message}';
    } catch (error) {
      // A crash of the parser leaves the analysis unusable.
      _sources = null;
      return 'crash: $error';
    }
  }
}

/// Why [test] fails if building it into [directory] ended in [refusal], or
/// null if it passes.
Future<String?> _outcome(
  UpstreamTest test,
  String root,
  String directory,
  String? refusal,
) async {
  final expectsRefusal =
      test.outcomes.contains('compile-time error') ||
      test.outcomes.contains('syntax error');
  if (refusal != null) {
    return expectsRefusal && refusal.startsWith('refused')
        ? null
        : _brief(refusal);
  }
  if (expectsRefusal) return 'accepted';
  _placeResources(test.path, directory);
  final (:code, :output, :errors) = await _run('$directory/program.exe', root);
  // What `timeout` gives when it had to kill the program.
  if (code == 137 || code == -9) return 'timeout';
  final passes = test.outcomes.contains('runtime error')
      ? code != 0
      : code == 0;
  if (!passes) return _brief(_reason(errors) ?? 'exit $code');
  // A program ends when nothing is left to wait for, also if a callback of the
  // test never ran, so an asynchronous test says that it finished.
  return output.contains('unittest-suite-wait-for-done') &&
          !output.contains('unittest-suite-success')
      ? 'unfinished'
      : null;
}

String? _reason(String errors) {
  final lines = const LineSplitter().convert(errors);
  final start = lines.indexWhere((line) => line.startsWith('Unhandled '));
  return lines.skip(start + 1).where((line) => line.isNotEmpty).firstOrNull;
}

/// The first line of [reason], without what differs from run to run.
String _brief(String reason) {
  final line = reason
      .split('\n')
      .first
      .replaceAll(RegExp(r'/\S*/sdk-test-\w+'), '')
      .replaceAll(RegExp(r'port = \d+'), 'port');
  return line.length > 200 ? line.substring(0, 200) : line;
}

/// Copies the files that the test at [path] looks for beside its script.
void _placeResources(String path, String directory) {
  final from = File(path).parent.path;
  for (final line in RegExp(
    r'^// OtherResources=(.*)$',
    multiLine: true,
  ).allMatches(File(path).readAsStringSync())) {
    for (final name in line[1]!.trim().split(RegExp(r'\s+'))) {
      final file = File('$from/$name');
      if (!file.existsSync()) continue;
      final target = File('$directory/$name');
      target.parent.createSync(recursive: true);
      file.copySync(target.path);
    }
  }
}

/// Runs [program] in [root] for at most a minute, and then ends it with all
/// that it started. A proxy of the host is not for the servers of a test.
Future<({int code, String output, String errors})> _run(
  String program,
  String root,
) async {
  final process = await Process.start(
    'timeout',
    ['--signal=KILL', '60', program],
    workingDirectory: root,
    includeParentEnvironment: false,
    environment: {
      for (final MapEntry(:key, :value) in Platform.environment.entries)
        if (!key.toLowerCase().endsWith('_proxy')) key: value,
    },
  );
  process.stdin.close().ignore();
  const text = Utf8Decoder(allowMalformed: true);
  final output = process.stdout.transform(text).join();
  final errors = process.stderr.transform(text).join();
  final code = await process.exitCode;
  // A process that the program left behind may hold its output open.
  Future<String> ended(Future<String> text) =>
      text.timeout(const Duration(seconds: 5), onTimeout: () => '');
  return (code: code, output: await ended(output), errors: await ended(errors));
}
