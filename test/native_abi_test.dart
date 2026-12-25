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

Future<void> _compile(List<String> args) async {
  final result = await command([...args]);
  expect(result, (code: 0, output: '', errors: ''));
}

Future<void> _call(String work, String library, LibraryKind kind) async {
  final loads = kind == .shared;
  final caller = '$work/caller.exe';
  await compileC([
    ...['-O2', '-iquote', work, '$_suite/caller.c', '-o', caller],
    if (loads) '-DLOAD' else library,
  ]);
  await expectResult(
    caller,
    (exitCode: 0, stdout: '49\n', stderr: ''),
    arguments: [if (loads) library],
  );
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
    test('C calls each export of ${kind.name} output', () async {
      await buildForC(
        source.path,
        kind,
        directory: work,
        options: CompileOptions(target: target),
      );
      await _call(work, '$work/exports.${kind.extension}', kind);
    });
    test(
      'the CLI emits the same ${kind.name} ABI without MIR simplification',
      () async {
        final output = '$work/exports.${kind.extension}';
        await _compile([
          source.path,
          '--no-simplify-mir',
          '--kind',
          kind.name,
          '--header',
          '$work/exports.h',
          '-o',
          output,
        ]);
        await _call(work, output, kind);
      },
    );
  }
  test('a later invocation cannot overwrite a retained native value', () async {
    final output = '$work/retained.exe';
    await commandKeeping('$_suite/retained.dart', const [], output);
    await _fixture(work);
    await expectResult(output, (
      exitCode: 0,
      stdout: '0\n1\n2\n',
      stderr: '',
    ), workingDirectory: work);
  });

  test(
    'loader failures and per-open lifetimes reach the right handler',
    () async {
      await _fixture(work);
      final exe = '$work/missing.exe';
      await commandKeeping('$_suite/missing.dart', const [], exe);
      await expectResult(exe, (
        exitCode: 0,
        stdout: '1\n2\n3\n4\n5\n',
        stderr: '',
      ), workingDirectory: work);
    },
  );

  for (final simple in [true, false]) {
    test(
      'Dart loads C and retains borrowed storage, simplify=$simple',
      () async {
        await _fixture(work);
        final exe = '$work/imports.exe';
        await commandKeeping('$_suite/imports.dart', [
          if (!simple) '--no-simplify-mir',
        ], exe);
        await expectResult(exe, (
          exitCode: 0,
          stdout: '41\n44\n-89\n-769\n-769\n14\n',
          stderr: '',
        ), workingDirectory: work);
      },
    );
  }
}
