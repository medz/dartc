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
    Future<void> Function(String tool, List<String> arguments) run,
    List<List<String>> options, {
    required (String compiler, String librarian) tools,
    required bool isMicrosoft,
  }) async {
    final (compiler, librarian) = tools;
    final assets = <String>[];
    if (isMicrosoft) {
      for (final (dll, function) in const [
        ('ucrtbase', 'malloc'),
        ('kernel32', 'MulDiv'),
      ]) {
        final names = '${work.path}\\$dll.def',
            library = '${work.path}\\$dll.lib';
        File(names).writeAsStringSync('LIBRARY $dll.dll\nEXPORTS\n$function\n');
        final machine = target.architecture == .arm64 ? 'arm64' : 'x64';
        await run(librarian, [
          ...['-def:$names', '-out:$library', '-machine:$machine'],
        ]);
        assets.addAll(['--asset', '$dll=$library']);
      }
    }
    for (final (i, more) in options.indexed) {
      final objects = <String>[];
      for (final name in ['windows', 'other']) {
        final object = '${work.path}\\$name$i.obj';
        await run(compiler, [
          ...more,
          '-c',
          File('test/static/$name.c').absolute.path,
          isMicrosoft ? '-Fo$object' : '-o$object',
        ]);
        objects.add(object);
      }
      final library = '${work.path}\\other$i.lib';
      await run(
        librarian,
        isMicrosoft
            ? ['-out:$library', objects.last]
            : ['rcs', library, objects.last],
      );
      final program = '${work.path}\\program$i.exe';
      // One needs the other, which is an asset of its own here.
      final built = await command([
        ...['build', 'test/static/windows.dart', '--no-hooks'],
        ...['--asset', 'library=${objects.first}'],
        ...['--asset', 'other=$library', ...assets, '-o', program],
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
      (tool, arguments) => _run('cmd', [
        '/c',
        'call',
        '${'${folder.stdout}'.trim()}\\VC\\Auxiliary\\Build\\vcvarsall.bat',
        ...[name, '&&', tool, '-nologo', ...arguments],
      ]),
      const [
        ['-Od', '-MD'],
        ['-O2', '-MT'],
        ['-O2', '-Gy', '-bigobj'],
      ],
      tools: ('cl', 'lib'),
      isMicrosoft: true,
    );
  });

  test('what LLVM makes', () async {
    await builds(
      (tool, arguments) => _run(tool, [
        if (tool == 'clang-cl' && target.architecture == .arm64)
          '--target=arm64-pc-windows-msvc',
        ...arguments,
      ]),
      const [
        ['-Od'],
        ['-O2', '-Gy'],
      ],
      tools: ('clang-cl', 'llvm-lib'),
      isMicrosoft: true,
    );
  });

  test(
    'what GCC makes',
    () => builds(
      _run,
      const [
        ['-O0'],
        ['-O2', '-ffunction-sections'],
      ],
      tools: ('gcc', 'ar'),
      isMicrosoft: false,
    ),
    skip: target.architecture == .arm64 ? 'not for this processor' : false,
  );
}

Future<void> _run(String executable, List<String> arguments) async {
  final run = await Process.run(executable, arguments);
  expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
}
