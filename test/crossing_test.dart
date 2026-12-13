@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Objects that the existing compiler makes cross into functions that `pub/`
/// builds, and come back.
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
  test(
    'a mixed caller publishes the list built by SSA and reads it back',
    () async {
      final program = await buildMixed(
        'test/crossing/publish.dart',
        const {'install', 'build', 'sum'},
        calledFromLegacy: const {'install', 'sum'},
        callsToLegacy: const {('install', 'publish')},
      );
      await expectRuns(program, output: '20060080000\n');
    },
  );

  for (final optimizations in [
    const {...Optimization.values},
    const <Optimization>{},
  ]) {
    final mir = optimizations.isEmpty ? ', without optimization' : '';
    for (final stress in [false, true]) {
      final mode = stress ? ', collecting at each allocation' : '';
      final options = CompileOptions(
        target: target,
        optimizations: optimizations,
        collectsAlways: stress,
      );
      test('weak edges across a mixed allocation$mir$mode', () async {
        final exe = await buildMixed(
          'test/crossing/observations.dart',
          const {'fresh', 'across'},
          calledFromLegacy: const {'fresh', 'across'},
          callsToLegacy: const {('across', 'collectInCaller')},
          options: options,
        );
        await expectRuns(exe, output: 'observed\n');
      });
      test('native ownership across callbacks and shutdown$mir$mode', () async {
        final exe = await buildMixed(
          'test/crossing/ownership.dart',
          const {'next', 'across'},
          calledFromLegacy: const {'next', 'across'},
          callsToLegacy: const {('across', 'nativeCall')},
          options: options,
        );
        final run = await runTestProgram(
          exe,
          arguments: ['${host.path}/owner'],
        );
        expect(run?.exitCode, 0, reason: run?.stderr);
        expect(run?.stdout, '924\nbalanced\n');
      });
      test('values cross in both directions$mir$mode', () async {
        final exe = await buildMixed(
          'test/crossing/values.dart',
          {
            'outer',
            'choose',
            if (optimizations.isEmpty) ...{
              'number',
              'flag',
              'text',
              'optional',
              'recordValue',
              'callback',
            },
          },
          calledFromLegacy: const {'outer', 'choose'},
          callsToLegacy: const {('outer', 'append')},
          options: options,
        );
        await expectRuns(exe, output: 'ok\n');
      });

      test('SSA allocations and mixed roots survive$mir$mode', () async {
        final exe = await buildMixed(
          'test/crossing/heap.dart',
          const {'combine', 'update', 'first'},
          calledFromLegacy: const {'combine', 'update', 'first'},
          options: options,
        );
        await expectRuns(exe, output: '16809984\n');
      });
    }

    test('objects cross between the two compilers'
        '${optimizations.isEmpty ? ', without optimization' : ''}', () async {
      final executable = await buildMixed(
        'test/crossing/objects.dart',
        const {'area', 'side', 'larger', 'second', 'link'},
        calledFromLegacy: const {'area', 'side', 'larger', 'second', 'link'},
        options: CompileOptions(target: target, optimizations: optimizations),
      );
      await expectRuns(executable, output: '616686296\n');
    });
  }
}
