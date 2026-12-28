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
      ...['build', 'pub/dartc_command/bin/dartc.dart', '--no-hooks'],
      ...['-o', compiler],
    ]);
    for (final (source, kind, files) in [
      ('assets/bindings', 'exe', ['made.exe']),
      ('library/steps', 'shared', ['made.dll', 'made.lib']),
    ]) {
      final arguments = ['build', 'test/$source.dart', '--emit', kind, '-o'];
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
    await _interrupt(compiler, work);
  }, timeout: const Timeout(Duration(minutes: 25)));
}

/// Presses Ctrl+C in a console where [compiler] runs a program that takes a
/// moment to end.
Future<void> _interrupt(String compiler, Directory work) async {
  final source = '${work.path}\\main.dart', told = '${work.path}\\told';
  File(source).writeAsStringSync(r'''
import 'dart:io';
Future<void> main(List<String> arguments) async {
  final told = File(arguments.single), signals = ProcessSignal.sigint.watch();
  final signal = signals.first;
  told.writeAsStringSync('started');
  await signal;
  await Future<void>.delayed(const Duration(milliseconds: 500));
  told.writeAsStringSync('closed');
  exitCode = 3;
}
''');
  final script = File('${work.path}\\press.ps1')
    ..writeAsStringSync('''
Add-Type -Namespace Test -Name Console -MemberDefinition @"
[DllImport("kernel32.dll")] public static extern bool FreeConsole();
[DllImport("kernel32.dll")] public static extern bool AttachConsole(uint id);
[DllImport("kernel32.dll")] public static extern bool SetConsoleCtrlHandler(IntPtr handler, bool add);
[DllImport("kernel32.dll")] public static extern bool GenerateConsoleCtrlEvent(uint what, uint group);
"@
\$dartc = Start-Process '$compiler' 'run "$source" "$told"' -PassThru -WindowStyle Hidden
\$null = \$dartc.Handle
while (-not (Test-Path '$told')) {
  if (\$dartc.HasExited) { exit 100 }
  Start-Sleep -Milliseconds 100
}
\$null = [Test.Console]::FreeConsole()
if (-not [Test.Console]::AttachConsole(\$dartc.Id)) { exit 101 }
\$null = [Test.Console]::SetConsoleCtrlHandler([IntPtr]::Zero, \$true)
if (-not [Test.Console]::GenerateConsoleCtrlEvent(0, 0)) { exit 102 }
if (-not \$dartc.WaitForExit(60000)) { exit 103 }
exit \$dartc.ExitCode
''');
  final programs = Directory('${work.path}\\programs')..createSync();
  final pressed = await Process.run(
    'powershell',
    ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script.path],
    environment: {'TEMP': programs.path, 'TMP': programs.path},
  );
  expect(pressed.exitCode, 3, reason: '${pressed.stdout}${pressed.stderr}');
  expect(File(told).readAsStringSync(), 'closed');
  final left = programs.listSync().map((entry) => entry.path);
  expect(left.where((path) => path.contains('dartc-run-')), isEmpty);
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
