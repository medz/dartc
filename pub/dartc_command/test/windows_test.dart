@TestOn('windows')
library;

import 'dart:convert';
import 'dart:io';

import 'package:dartc_command/dartc_command.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

/// Programs that need what no library of Windows exports, `snprintf`, or
/// arguments.
const _others = {'foreign.dart', 'packages.dart'};

/// The programs that the suites of the other hosts run, which reach `pub/`
/// through `src/`. That knows no Windows. Each prints what its `.out` file
/// holds, with the line endings that `print` has here, or nothing.
void main() {
  final checkout = Directory('pub').existsSync()
      ? Directory.current.uri
      : Directory.current.uri.resolve('../../');
  final libraries = StandardLibraries.read(checkout);
  late final Directory work;
  setUpAll(() => work = Directory.systemTemp.createTempSync('dartc-windows-'));
  tearDownAll(() => work.deleteSync(recursive: true));
  for (final directory in [
    'test/isolates',
    'test/objects',
    'test/programs',
    'test/suspension',
    'pub/dartc_libraries/test/programs',
    'pub/dartc_command/test/windows',
  ]) {
    for (final file in Directory.fromUri(
      checkout.resolve('$directory/'),
    ).listSync()) {
      final path = file.absolute.path;
      if (!path.endsWith('.dart')) continue;
      final name = file.uri.pathSegments.last;
      if (_others.contains(name)) continue;
      test('$directory/$name', () async {
        final expected = File(path.replaceFirst(RegExp(r'dart$'), 'out'));
        final executable = '${work.path}\\$name.exe';
        final told = StringBuffer();
        final code = await runCommand(
          [path, '--enable-asserts', '-o', executable],
          libraries,
          output: told,
          errors: told,
        );
        expect(code, 0, reason: '$told');
        final result = Process.runSync(
          executable,
          const [],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );
        expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
        expect(
          result.stdout,
          expected.existsSync()
              ? expected.readAsStringSync().replaceAll('\n', '\r\n')
              : '',
        );
      });
    }
  }
}
