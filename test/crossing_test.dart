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

  test(
    'the main stack guard follows the process limit across mixed calls',
    () async {
      final program = await buildMixed(
        'test/crossing/stack.dart',
        const {'advance'},
        calledFromLegacy: const {'advance'},
      );
      Future<int> depth(int kib) async {
        final run = await Process.run('/bin/sh', [
          '-c',
          r'ulimit -S -s "$1" && exec "$2"',
          'stack',
          '$kib',
          program,
        ]);
        expect(run.exitCode, 0, reason: '${run.stderr}');
        return int.parse(run.stdout as String);
      }

      final small = await depth(512);
      expect(small, greaterThan(0));
      expect(await depth(1536), greaterThan(small));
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
          const {'next', 'across', 'respond'},
          calledFromLegacy: const {'next', 'across', 'respond'},
          callsToLegacy: const {
            ('across', 'register'),
            ('across', 'nativeCall'),
          },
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
        const bodies = {
          'outer',
          'choose',
          'number',
          'flag',
          'text',
          'optional',
          'recordValue',
          'callback',
        };
        final exe = await buildMixed(
          'test/crossing/values.dart',
          bodies,
          calledFromLegacy: bodies,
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
      test('an inlined constructor can change dispatch$mir$mode', () async {
        final exe = await buildMixed(
          'test/crossing/inlined.dart',
          const {'make'},
          calledFromLegacy: const {'make'},
          options: options,
        );
        await expectRuns(exe, output: '11\n22\n');
      });
      test('dispatch and aliases across mixed calls$mir$mode', () async {
        const bodies = {'area', 'side', 'larger', 'second', 'link'};
        final exe = await buildMixed(
          'test/crossing/objects.dart',
          bodies,
          calledFromLegacy: bodies,
          options: options,
        );
        await expectRuns(exe, output: '616686296\n');
      });
    }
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
