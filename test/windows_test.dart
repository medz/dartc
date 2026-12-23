@TestOn('windows')
@Timeout(Duration(minutes: 6))
library;

import 'dart:io';

import 'package:dartc_command/dartc_command.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

import 'support/compile.dart' show runTestProgram;
import 'support/parallel_outputs.dart';

void main() {
  final checkout = Directory.current.uri;
  final libraries = StandardLibraries.read(checkout);
  // Programs that share independent work with helpers print the same as others.
  // Other hosts watch the threads too.
  const n = '24000000';
  for (final (program, runs) in [
    (
      'loops',
      [
        ([n, '24000001'], sum),
        ([n, 'then', '24000001'], '1910840427'),
        ([n, 'tails', '1000000'], '3634911744'),
      ],
    ),
    (
      'contexts',
      [
        for (final MapEntry(:key, :value) in contextOutputs.entries)
          ([key, n], value.join('\n')),
      ],
    ),
    (
      'services',
      [
        for (final MapEntry(:key, :value) in serviceOutputs.entries)
          ([key, n], value),
      ],
    ),
    (
      'isolates',
      [
        ([n], sum),
        ([n, 'many'], '{$sum}'),
        ([n, 'exhausted'], sum),
      ],
    ),
  ]) {
    test('parallel $program', () async {
      final executable = await _build(
        libraries,
        checkout.resolve('test/parallel/$program.dart').toFilePath(),
        const ['--parallel'],
      );
      for (final (arguments, expected) in runs) {
        final run = (await runTestProgram(executable, arguments: arguments))!;
        expect(
          (run.exitCode, run.stdout),
          (0, '$expected\n'),
          reason: run.stderr,
        );
      }
    });
  }

  // The compiler finds the libraries of Dart from where it lies.
  test('dartc compiles itself and then others', () async {
    final work = Directory('.dart_tool').absolute.createTempSync('dartc-');
    addTearDown(() => work.deleteSync(recursive: true));
    final compiler = '${work.path}\\bin\\dartc.exe';
    await _dartc(libraries, [
      ...['pub/dartc_command/bin/dartc.dart', '--no-hooks', '-o', compiler],
    ]);
    for (final (source, kind, files) in [
      ('assets/bindings', 'exe', ['made.exe']),
      ('library/steps', 'shared', ['made.dll', 'made.lib']),
    ]) {
      final arguments = ['test/$source.dart', '--kind', kind, '-o'];
      final path = '${work.path}\\$kind';
      await _dartc(libraries, [...arguments, '$path\\here\\${files.first}']);
      expect(
        await runTestProgram(
          compiler,
          arguments: [...arguments, '$path\\there\\${files.first}'],
        ),
        (exitCode: 0, stdout: '', stderr: ''),
      );
      for (final file in files) {
        expect(
          File('$path\\there\\$file').readAsBytesSync(),
          File('$path\\here\\$file').readAsBytesSync(),
        );
      }
    }
  }, timeout: const Timeout(Duration(minutes: 25)));
}

/// Gives the executable of the program at [path].
Future<String> _build(
  StandardLibraries libraries,
  String path,
  List<String> options,
) async {
  final work = Directory.systemTemp.createTempSync('dartc-windows-');
  addTearDown(() => work.deleteSync(recursive: true));
  final executable = '${work.path}\\program.exe';
  await _dartc(libraries, [path, ...options, '-o', executable]);
  return executable;
}

Future<void> _dartc(StandardLibraries libraries, List<String> arguments) async {
  final told = StringBuffer();
  final code = await runCommand(
    arguments,
    libraries,
    output: told,
    errors: told,
  );
  expect(code, 0, reason: '$told');
}
