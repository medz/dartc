@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/c.dart';
import 'support/compile.dart';

const _suite = 'test/library/abi';

/// The loader of Windows completes a name without an extension.
Future<void> _fixture(String work) => compileSharedC(
  '$_suite/fixture.c',
  '$work/${Platform.isWindows ? 'fixture.dll' : 'fixture'}',
);

Future<void> _compile(List<String> args, {required bool strict}) async {
  final result = await command([
    ...args,
    if (strict) '--only-ssa',
    '--report-backend',
  ]);
  expect(result, (
    code: 0,
    output: 'backend=ssa target=${target.label.replaceAll('_', '-')}\n',
    errors: '',
  ));
}

Future<void> _call(String work, String library, LibraryKind kind) async {
  final loads = kind == .shared;
  final caller = '$work/caller.exe';
  await compileC([
    ...['-O2', '-iquote', work, '$_suite/caller.c', '-o', caller],
    if (loads) '-DLOAD' else library,
  ]);
  expect(await runTestProgram(caller, arguments: [if (loads) library]), (
    exitCode: 0,
    stdout: '49\n',
    stderr: '',
  ));
}

void main() {
  late String work;
  setUp(() {
    final dir = Directory.systemTemp.createTempSync('dartc-abi-');
    work = dir.path;
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  final source = File('$_suite/exports.dart').absolute;
  for (final kind in LibraryKind.values) {
    test('C calls the named SSA bodies from ${kind.name} output', () async {
      await buildForC(
        source.path,
        kind,
        directory: work,
        options: CompileOptions(target: target),
        bodies: [
          ...['add', 'move', 'step', 'edit', 'translate', 'replace', 'update'],
          ...['change', 'echo', 'overflow', 'increment', 'store', 'narrow'],
        ],
      );
      await _call(work, '$work/exports.${kind.extension}', kind);
    });
    test(
      'the CLI emits the same ${kind.name} ABI without MIR simplification',
      () async {
        for (final strict in [false, true]) {
          final output = '$work/exports-$strict.${kind.extension}';
          await _compile([
            source.path,
            '--no-simplify-mir',
            '--kind',
            kind.name,
            '--header',
            '$work/exports.h',
            '-o',
            output,
          ], strict: strict);
          await _call(work, output, kind);
        }
      },
    );
  }
  test('a later invocation cannot overwrite a retained native value', () async {
    final output = '$work/retained.exe';
    final result = await command([
      '$_suite/retained.dart',
      '--only-ssa',
      '-o',
      output,
    ]);
    expect(result.code, 0, reason: result.errors);
    await _fixture(work);
    expect(await runTestProgram(output, workingDirectory: work), (
      exitCode: 0,
      stdout: '0\n1\n2\n',
      stderr: '',
    ));
  });

  test(
    'loader failures and per-open lifetimes reach the right handler',
    () async {
      await _fixture(work);
      for (final strict in [false, true]) {
        final exe = '$work/missing-$strict.exe';
        await _compile(['$_suite/missing.dart', '-o', exe], strict: strict);
        expect(await runTestProgram(exe, workingDirectory: work), (
          exitCode: 0,
          stdout: '1\n2\n3\n4\n5\n',
          stderr: '',
        ));
      }
    },
  );

  for (final simple in [true, false]) {
    test(
      'Dart loads C and retains borrowed storage, simplify=$simple',
      () async {
        await _fixture(work);
        for (final strict in [false, true]) {
          final exe = '$work/imports-$strict.exe';
          await _compile([
            '$_suite/imports.dart',
            if (!simple) '--no-simplify-mir',
            '-o',
            exe,
          ], strict: strict);
          expect(await runTestProgram(exe, workingDirectory: work), (
            exitCode: 0,
            stdout: '41\n44\n-89\n-769\n14\n',
            stderr: '',
          ));
        }
      },
    );
  }
}
