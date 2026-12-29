import 'dart:convert' show Utf8Codec, jsonEncode;
import 'dart:io';
import 'dart:math' show max;

import 'package:dartc_sources/dartc_sources.dart' show Packages;

import 'options.dart';
import 'test_files.dart';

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
    File(options.source).writeAsStringSync(_entryOf(files));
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
  final failed = <String>[], environment = options.environment;
  final program = File(options.output).absolute.path;
  var next = 0;
  Future<void> work() async {
    while (next < files.length) {
      final number = next++;
      final TestFile(:path, :package) = files[number];
      final result = await Process.run(
        program,
        ['$number'],
        workingDirectory: package,
        environment: environment,
        stdoutEncoding: _text,
        stderrEncoding: _text,
      );
      final code = result.exitCode;
      final lines = [
        for (final text in ['${result.stdout}', '${result.stderr}'])
          if (text.trim().isNotEmpty) text.trimRight(),
        if (code != _passed && code != 1)
          'The process ended with exit code $code before its tests did.',
      ].join('\n');
      output.writeln('$path:${lines.contains('\n') ? '\n' : ' '}$lines');
      if (code != _passed) failed.add(path);
    }
  }

  final concurrency =
      options.concurrency ?? max(1, Platform.numberOfProcessors ~/ 2);
  final workers = [for (var i = 0; i < concurrency; i++) work()];
  for (final worker in workers) {
    await worker;
  }
  if (failed.isEmpty) {
    output.writeln(
      files.length == 1
          ? '1 file passed.'
          : 'All ${files.length} files passed.',
    );
    return 0;
  }
  output.writeln('${failed.length} of ${files.length} files failed:');
  for (final path in failed) {
    output.writeln('  $path');
  }
  return 1;
}

const _text = Utf8Codec(allowMalformed: true);

/// The exit code of tests that pass. It is not 0, which a test may end the
/// process with before others have run. Tests that fail give 1.
const _passed = 79;

/// The program that runs the tests of the one of [files] whose number it is
/// given. Nothing that they leave open keeps it from ending.
String _entryOf(List<TestFile> files) {
  final tests = StringBuffer(), imports = StringBuffer();
  for (final library in [
    'dart:io',
    'package:test/test.dart',
    'package:test_core/src/direct_run.dart',
  ]) {
    imports.writeln("import '$library';");
  }
  for (var i = 0; i < files.length; i++) {
    final TestFile(:path, :timeout) = files[i];
    final uri = jsonEncode('${File(path).absolute.uri}')
        .replaceAll(r'$', r'\$');
    imports.writeln('import $uri as t$i;');
    tests.writeln(
      timeout == null
          ? '  () => _start(t$i.main),'
          // A comment can be at the end.
          : '  () => _limit(t$i.main, $timeout\n),',
    );
  }
  return '''
$imports
final _tests = <Object? Function()>[
$tests];

Object? _start(Function main) =>
    main is Object? Function() ? main() : main(const <String>[]);

void _limit(Function main, Timeout timeout) => group('', timeout: timeout, () {
  if (_start(main) is Future) {
    throw UnsupportedError('@Timeout needs a main that is not asynchronous');
  }
});

Future<void> main(List<String> arguments) async {
  final passed = await directRunTests(() async {
    await _tests[int.parse(arguments.single)]();
  });
  await stdout.flush();
  exit(passed ? $_passed : 1);
}
''';
}
