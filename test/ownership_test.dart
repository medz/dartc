@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  late Directory host;
  setUpAll(() async {
    host = Directory.systemTemp.createTempSync('dartc-ownership-');
    addTearDown(() => host.deleteSync(recursive: true));
    final cc = await Process.run('cc', [
      '-Wall',
      '-Werror',
      '-fPIC',
      '-pthread',
      if (Platform.isMacOS) '-dynamiclib' else '-shared',
      'test/crossing/ownership.c',
      '-o',
      '${host.path}/owner',
    ]);
    expect(cc.exitCode, 0, reason: '${cc.stderr}');
  });
  for (final stress in [false, true]) {
    final mode = stress ? ', collecting at each allocation' : '';
    final options = CompileOptions(target: target, collectsAlways: stress);
    test('weak edges across a mixed allocation$mode', () async {
      final exe = await buildMixed(
        'test/crossing/observations.dart',
        const {'fresh', 'across'},
        calledFromLegacy: const {'fresh', 'across'},
        callsToLegacy: const {('across', 'collectInCaller')},
        options: options,
      );
      await expectRuns(exe, output: 'observed\n');
    });
    test('native ownership across callbacks and shutdown$mode', () async {
      final exe = await buildMixed(
        'test/crossing/ownership.dart',
        const {'next', 'across', 'respond'},
        calledFromLegacy: const {'next', 'across', 'respond'},
        callsToLegacy: const {('across', 'register'), ('across', 'nativeCall')},
        options: options,
      );
      final run = await runTestProgram(exe, arguments: ['${host.path}/owner']);
      expect(run?.exitCode, 0, reason: run?.stderr);
      expect(run?.stdout, '924\nbalanced\n');
    });
  }

  test('the weak key and C callback bodies run through SSA alone', () async {
    String uri(String name) =>
        File('test/crossing/$name.dart').absolute.uri.toString();
    final program = await build(
      'test/crossing/callback.dart',
      options: CompileOptions(target: target, collectsAlways: true),
      contract: SsaExecutableContract(
        requiredBodies: {
          (library: uri('observations'), name: 'fresh'),
          (library: uri('ownership'), name: 'respond'),
        },
      ),
    );
    await expectRuns(program, output: '22\n');
  });
}
