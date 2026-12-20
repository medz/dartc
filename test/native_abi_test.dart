@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

const _suite = 'test/library/abi';

Future<void> _cc(List<String> args) async {
  final cc = await Process.run('cc', ['-Wall', '-Werror', '-O2', ...args]);
  expect(cc.exitCode, 0, reason: '${cc.stderr}');
}

Future<void> _fixture(String work) => _cc([
  if (Platform.isMacOS) '-dynamiclib' else ...['-shared', '-fPIC'],
  '$_suite/fixture.c',
  '-pthread',
  '-o',
  '$work/fixture',
]);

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
  final caller = '$work/caller';
  await _cc([
    '-iquote',
    work,
    '$_suite/caller.c',
    if (loads) ...['-DLOAD', if (Platform.isLinux) '-ldl'] else library,
    '-o',
    caller,
  ]);
  final run = await Process.run(caller, [if (loads) library]);
  expect((run.exitCode, run.stdout), (0, '49\n'), reason: '${run.stderr}');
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
    final suffix = switch (kind) {
      .object => 'o',
      .static => 'a',
      .shared => Platform.isMacOS ? 'dylib' : 'so',
    };
    test('C calls the named SSA bodies from ${kind.name} output', () async {
      final output = '$work/exports.$suffix';
      final (:bytes, :header, backend: _, fallback: _) = await buildLibrary(
        source.path,
        kind,
        await packagedSdk(target),
        options: CompileOptions(target: target),
        name: output,
        ssaContract: SsaObjectContract(
          allowsLegacy: false,
          requiredBodies: {
            for (final name in [
              'add',
              'move',
              'step',
              'edit',
              'translate',
              'replace',
              'update',
              'change',
              'echo',
              'overflow',
              'increment',
              'store',
              'narrow',
            ])
              (library: source.uri.toString(), name: name),
          },
        ),
      );
      File(output).writeAsBytesSync(bytes);
      File('$work/exports.h').writeAsStringSync(header);
      await _call(work, output, kind);
    });
    test(
      'the CLI emits the same ${kind.name} ABI without MIR simplification',
      () async {
        for (final strict in [false, true]) {
          final output = '$work/exports-$strict.$suffix';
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
    final result = await command([
      '$_suite/retained.dart',
      '--only-ssa',
      '-o',
      '$work/retained',
    ]);
    expect(result.code, isNot(0));
    expect(result.errors, contains('Not supported yet: `origin(i, i + 1)`'));
  });

  test(
    'loader failures and per-open lifetimes reach the right handler',
    () async {
      await _fixture(work);
      for (final strict in [false, true]) {
        final exe = '$work/missing-$strict';
        await _compile(['$_suite/missing.dart', '-o', exe], strict: strict);
        final run = await Process.run(exe, const [], workingDirectory: work);
        expect(
          (run.exitCode, run.stdout),
          (0, '1\n2\n3\n4\n5\n'),
          reason: run.stderr.toString(),
        );
      }
    },
  );

  for (final simple in [true, false]) {
    test(
      'Dart loads C and retains borrowed storage, simplify=$simple',
      () async {
        await _fixture(work);
        for (final strict in [false, true]) {
          final exe = '$work/imports-$strict';
          await _compile([
            '$_suite/imports.dart',
            if (!simple) '--no-simplify-mir',
            '-o',
            exe,
          ], strict: strict);
          final run = await Process.run(exe, const [], workingDirectory: work);
          expect(
            (run.exitCode, run.stdout),
            (0, '41\n44\n-89\n-769\n14\n'),
            reason: '${run.stderr}',
          );
        }
      },
    );
  }
}
