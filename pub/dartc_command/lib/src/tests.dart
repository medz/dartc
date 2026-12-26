import 'dart:convert' show jsonEncode, utf8;
import 'dart:io';
import 'dart:math' show max, min;
import 'dart:typed_data' show BytesBuilder;

import 'package:dartc_sources/dartc_sources.dart';

import 'options.dart';
import 'programs.dart';
import 'test_files.dart';

/// Builds one program of all tests that [options] name and runs it once for
/// each file, so that no file finds what another one left.
Future<int> runTests(
  CommandOptions options,
  StandardLibraries libraries,
  StringSink output,
) async {
  final all = TestFile.below(options.arguments);
  final files = [
    for (final file in all)
      if (file.skipped == null) file,
  ];
  for (final TestFile(:path, :skipped) in all) {
    if (skipped != null) output.writeln('$path: skipped, $skipped');
  }
  if (files.isEmpty) {
    output.writeln('There are no tests to run.');
    return all.isEmpty ? 1 : 0;
  }
  // Below the package, so that it finds the packages that the tests use.
  final entry = File('.dart_tool/dartc/test.dart')
    ..createSync(recursive: true)
    ..writeAsStringSync(_entryOf(files));
  return withProgram(options, libraries, output, 'test', source: entry.path, (
    program,
    programs,
  ) async {
    final failed = <String>[];
    var next = 0;
    Future<void> work() async {
      while (next < files.length && !programs.isAsked) {
        final number = next++, path = files[number].path;
        final told = BytesBuilder(copy: false);
        final code = await programs.run(() async {
          final process = await Process.start(program, ['$number']);
          process.stdout.listen(told.add);
          process.stderr.listen(told.add);
          return process;
        });
        final text = utf8.decode(told.takeBytes(), allowMalformed: true);
        final lines = [
          if (text.trim().isNotEmpty) text.trimRight(),
          // Tests that fail give 1.
          if (code > 1) 'The process ended with exit code $code.',
        ].join('\n');
        output.writeln('$path:${lines.contains('\n') ? '\n' : ' '}$lines');
        if (code != 0) failed.add(path);
      }
    }

    final concurrency =
        options.concurrency ?? max(1, Platform.numberOfProcessors ~/ 2);
    await Future.wait([
      for (var i = 0; i < min(concurrency, files.length); i++) work(),
    ]);
    if (programs.isAsked) return 130;
    if (failed.isEmpty) {
      output.writeln('All ${files.length} files passed.');
      return 0;
    }
    output.writeln('${failed.length} of ${files.length} files failed:');
    failed.map((path) => '  $path').forEach(output.writeln);
    return 1;
  });
}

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
  for (final (i, TestFile(:path, :timeout)) in files.indexed) {
    final uri = jsonEncode('${File(path).absolute.uri}')
        .replaceAll(r'$', r'\$');
    imports.writeln('import $uri as t$i;');
    tests.writeln(
      timeout == null
          ? '  () => _start(t$i.main),'
          : "  () => group('', () => _start(t$i.main), timeout: $timeout),",
    );
  }
  return '''
$imports
final _tests = <Object? Function()>[
$tests];

Object? _start(Function main) =>
    main is Object? Function() ? main() : main(const <String>[]);

Future<void> main(List<String> arguments) async {
  final passed = await directRunTests(() async {
    await _tests[int.parse(arguments.single)]();
  });
  await stdout.flush();
  exit(passed ? 0 : 1);
}
''';
}
