@TestOn('windows')
library;

import 'dart:io';

import 'package:dartc_command/dartc_command.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

import 'support/compile.dart' show runTestProgram;

void main() {
  final checkout = Directory.current.uri;
  final libraries = StandardLibraries.read(checkout);
  // The compiler finds the libraries of Dart from where it lies.
  test('dartc compiles itself and then others', () async {
    final work = Directory('.dart_tool').absolute.createTempSync('dartc-');
    addTearDown(() => _delete(work));
    final compiler = '${work.path}\\bin\\dartc.exe';
    await _dartc(libraries, [
      ...['pub/dartc_command/bin/dartc.dart', '--no-hooks', '-o', compiler],
    ]);
    for (final (source, kind, files) in [
      ('assets/bindings', 'exe', ['made.exe']),
      ('library/steps', 'shared', ['made.dll', 'made.lib']),
    ]) {
      final arguments = ['test/$source.dart', '--emit', kind, '-o'];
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

/// Deletes [directory]. Another program, such as a service of Windows, can have
/// a new program open for a moment, which refuses that. What stays open is a
/// failure, which names the files that are left.
Future<void> _delete(Directory directory) async {
  final waited = Stopwatch()..start();
  var told = false;
  while (true) {
    try {
      return directory.deleteSync(recursive: true);
    } on FileSystemException catch (e) {
      // ERROR_SHARING_VIOLATION
      if (e.osError?.errorCode != 32) rethrow;
      if (waited.elapsed > const Duration(seconds: 30)) {
        fail('$e\nLeft: ${directory.listSync(recursive: true)}');
      }
      if (!told) print('$e Trying again.');
      told = true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}
