import 'dart:convert' show Utf8Codec;
import 'dart:io';
import 'dart:math' show max;

import 'package:dartc_sources/dartc_sources.dart' show Packages;

import 'options.dart';
import 'test_files.dart';
import 'test_program.dart';

/// Runs each file with tests that [options] name in a process of its own, so
/// that no file finds what another one left, in the directory of its package.
/// [build] makes the one program that has all their tests.
Future<int> runTests(
  CommandOptions options,
  StringSink output,
  Future<void> Function() build,
) async {
  final all = TestFile.below(options.arguments), files = <TestFile>[];
  for (final file in all) {
    if (file.skipped case final reason?) {
      output.writeln('${file.path}: skipped, $reason');
    } else {
      files.add(file);
    }
  }
  if (files.isEmpty) {
    output.writeln('There are no tests to run.');
    return all.isEmpty ? 1 : 0;
  }
  if (Packages.around(options.source)['test'] == null) {
    throw UsageError('The tests need package:test. Run "dartc add -d test".');
  }
  // The sources and the program stay below the package, where the tests find
  // its packages. Another dartc waits until these tests have run.
  final lock = (File(
    '${options.source}.lock',
  )..createSync(recursive: true)).openSync(mode: .write);
  try {
    lock.lockSync(.blockingExclusive);
    File(options.source).writeAsStringSync(testProgramOf(files));
    await build();
    return await _runEach(files, options, output);
  } finally {
    lock.closeSync();
  }
}

/// Runs the program that [options] name for each of [files].
Future<int> _runEach(
  List<TestFile> files,
  CommandOptions options,
  StringSink output,
) async {
  final failed = <String>[], reasons = <String>{};
  final environment = options.environment;
  final program = File(options.output).absolute.path;
  var next = 0, count = 0, skips = false;
  Future<void> work() async {
    while (next < files.length) {
      final number = next++;
      final TestFile(:path, :package) = files[number];
      final result = await Process.run(
        program,
        ['$number', ...options.choice],
        workingDirectory: package,
        environment: environment,
        stdoutEncoding: _text,
        stderrEncoding: _text,
      );
      final code = result.exitCode;
      if (code == notChosen) {
        reasons.add('${result.stderr}'.trimRight());
        continue;
      }
      if (code == skipped) {
        skips = true;
      } else {
        count++;
      }
      final lines = [
        for (final text in ['${result.stdout}', '${result.stderr}'])
          if (text.trim().isNotEmpty) text.trimRight(),
        if (code != passed && code != skipped && code != 1)
          'The process ended with exit code $code before its tests did.',
      ].join('\n');
      output.writeln('$path:${lines.contains('\n') ? '\n' : ' '}$lines');
      if (code != passed && code != skipped) failed.add(path);
    }
  }

  final concurrency =
      options.concurrency ?? max(1, Platform.numberOfProcessors ~/ 2);
  final workers = [for (var i = 0; i < concurrency; i++) work()];
  for (final worker in workers) {
    await worker;
  }
  if (count == 0) {
    output.writeln('There are no such tests to run.');
    reasons.where((reason) => reason != '').forEach(output.writeln);
    return skips ? 0 : 1;
  }
  if (failed.isEmpty) {
    output.writeln(count == 1 ? '1 file passed.' : 'All $count files passed.');
    return 0;
  }
  output.writeln('${failed.length} of $count files failed:');
  for (final path in failed) {
    output.writeln('  $path');
  }
  return 1;
}

const _text = Utf8Codec(allowMalformed: true);
