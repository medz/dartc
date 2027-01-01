@TestOn('windows')
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// What each compiler for Windows makes of C becomes part of a program.
void main() {
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('dartc-static-'));
  tearDown(() => work.deleteSync(recursive: true));

  Future<void> builds(
    Future<void> Function(List<String> arguments) compile,
    List<List<String>> options, {
    required bool isMicrosoft,
  }) async {
    for (final (i, more) in options.indexed) {
      final objects = <String>[];
      for (final name in ['windows', 'other']) {
        final object = '${work.path}\\$name$i.obj';
        await compile([
          ...more,
          '-c',
          File('test/static/$name.c').absolute.path,
          isMicrosoft ? '-Fo$object' : '-o$object',
        ]);
        objects.add(object);
      }
      final program = '${work.path}\\program$i.exe';
      // One needs the other, which is an asset of its own here.
      final built = await command([
        ...['build', 'test/static/windows.dart', '--no-hooks'],
        ...['--asset', 'library=${objects.first}'],
        ...['--asset', 'other=${objects.last}', '-o', program],
      ]);
      expect(built.code, 0, reason: '$more: ${built.errors}');
      for (final arguments in const [
        <String>[],
        ['exits'],
      ]) {
        expect(await runTestProgram(program, arguments: arguments), (
          exitCode: arguments.length * 3,
          stdout: '''
[14, 49, 48]
[70, 11, 14, 7]
zero one two three four five six many
[16, 23, 4, 1, 4, 66, 1, -1]
[1.4142135623730951, 16]
[11, 15]
[1, 1, 1]
${isMicrosoft ? '424\nsix 7' : '420\nsix'}''',
          stderr: '',
        ), reason: '$more');
      }
    }
  }

  test('what the compiler of Microsoft makes', () async {
    final folder = await Process.run(
      r'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe',
      ['-latest', '-products', '*', '-property', 'installationPath'],
    );
    final name = target.architecture == .arm64 ? 'arm64' : 'amd64';
    await builds(
      (arguments) => _run('cmd', [
        '/c',
        'call',
        '${'${folder.stdout}'.trim()}\\VC\\Auxiliary\\Build\\vcvarsall.bat',
        ...[name, '&&', 'cl', '-nologo', ...arguments],
      ]),
      const [
        ['-Od', '-MD'],
        ['-O2', '-MT'],
        ['-O2', '-Gy', '-bigobj'],
      ],
      isMicrosoft: true,
    );
  });

  test('what LLVM makes', () async {
    await builds(
      (arguments) => _run('clang-cl', [
        if (target.architecture == .arm64) '--target=arm64-pc-windows-msvc',
        ...arguments,
      ]),
      const [
        ['-Od'],
        ['-O2', '-Gy'],
      ],
      isMicrosoft: true,
    );
  });

  test(
    'what GCC makes',
    () => builds((arguments) => _run('gcc', arguments), const [
      ['-O0'],
      ['-O2', '-ffunction-sections'],
    ], isMicrosoft: false),
    skip: target.architecture == .arm64 ? 'not for this processor' : false,
  );
}

Future<void> _run(String executable, List<String> arguments) async {
  final run = await Process.run(executable, arguments);
  expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
}
