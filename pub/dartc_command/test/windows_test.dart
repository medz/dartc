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

const _libraryTests = [
  'convert',
  'developer',
  'elementary',
  'math',
  'typed_data',
  'io/http',
  'io/sockets',
  'io/web_sockets',
  'io/zlib',
];

/// The programs that the suites of the other hosts run, which reach `pub/`
/// through `src/`. That knows no Windows. Each prints what its `.out` file
/// holds, with the line endings that `print` has here, or nothing.
void main() {
  final checkout = Directory('pub').existsSync()
      ? Directory.current.uri
      : Directory.current.uri.resolve('../../');
  final libraries = StandardLibraries.read(checkout);

  // What these say on the Dart VM, as `test/libraries_test.dart` has it.
  for (final name in _libraryTests) {
    test(name, () async {
      final source = File.fromUri(
        checkout.resolve('pub/dartc_libraries/test/vm/$name.dart'),
      ).readAsStringSync();
      final checks = checkout.resolve('test/support/checks.dart');
      // Below a package whose configuration names what the program imports.
      final place = Directory.fromUri(checkout.resolve('.dart_tool/'))
          .createTempSync('libraries-');
      addTearDown(() => place.deleteSync(recursive: true));
      final program = File('${place.path}\\main.dart')
        ..writeAsStringSync(
          source
              .replaceAll('package:dartc_libraries/io/io.dart', 'dart:io')
              .replaceAll('package:dartc_libraries/math/math.dart', 'dart:math')
              .replaceAll('package:test/test.dart', '$checks'),
        );
      await _check(libraries, program.path);
    });
  }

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
        await _check(
          libraries,
          path,
          expected: expected.existsSync()
              ? expected.readAsStringSync().replaceAll('\n', '\r\n')
              : '',
        );
      });
    }
  }
}

/// Builds the program at [path] and runs it.
Future<void> _check(
  StandardLibraries libraries,
  String path, {
  String expected = '',
}) async {
  final work = Directory.systemTemp.createTempSync('dartc-windows-');
  addTearDown(() => work.deleteSync(recursive: true));
  final executable = '${work.path}\\program.exe';
  final told = StringBuffer();
  final code = await runCommand(
    [path, '--enable-asserts', '-o', executable],
    libraries,
    output: told,
    errors: told,
  );
  expect(code, 0, reason: '$told');
  final result = await Process.run(
    executable,
    const [],
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  expect(result.stdout, expected);
}
