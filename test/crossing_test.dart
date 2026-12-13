@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Objects that the existing compiler makes cross into functions that `pub/`
/// builds, and come back.
void main() {
  test(
    'a mixed caller publishes the list built by SSA and reads it back',
    () async {
      final program = await buildMixed(
        'test/crossing/publish.dart',
        const {'install', 'build', 'sum'},
        callsToLegacy: const {('install', 'publish')},
      );
      await expectRuns(program, output: '20060080000\n');
    },
  );

  for (final stress in [false, true]) {
    final mode = stress ? 'collecting before every allocation' : 'normally';
    final options = CompileOptions(
      target: target,
      collectsAlways: stress,
      parallel: stress ? .auto : .off,
    );
    test('weak references, attached data and Dart finalizers $mode', () async {
      final exe = await buildMixed('test/crossing/lifetimes.dart', {
        'create',
      }, options: options);
      await expectRuns(exe, output: 'ok\n');
    });
    test('native roots, callbacks, detach and shutdown $mode', () async {
      final dir = Directory.systemTemp.createTempSync('dartc-resource-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final probe = '${dir.path}/probe.${Platform.isMacOS ? 'dylib' : 'so'}';
      final cc = await Process.run('cc', [
        '-Wall',
        '-Werror',
        if (Platform.isMacOS) '-dynamiclib' else ...['-shared', '-fPIC'],
        'test/crossing/resource.c',
        '-pthread',
        '-o',
        probe,
      ]);
      expect(cc.exitCode, 0, reason: '${cc.stderr}');
      final exe = await buildMixed('test/crossing/resources.dart', {
        'create',
      }, options: options);
      final result = await runTestProgram(exe, arguments: [probe]);
      if (result == null) return;
      expect(
        (result.exitCode, result.stdout),
        (0, 'ok\n'),
        reason: result.stderr,
      );
      expect(result.stderr.split(''), unorderedEquals(['1', '3', '4']));
    });
  }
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
          callsToLegacy: const {('outer', 'append')},
          options: options,
        );
        await expectRuns(exe, output: 'ok\n');
      });

      test('SSA allocations and mixed roots survive$mir$mode', () async {
        final exe = await buildMixed('test/crossing/heap.dart', const {
          'combine',
          'update',
          'first',
        }, options: options);
        await expectRuns(exe, output: '16809984\n');
      });
    }

    test('objects cross between the two compilers'
        '${optimizations.isEmpty ? ', without optimization' : ''}', () async {
      final executable = await buildMixed('test/crossing/objects.dart', const {
        'area',
        'side',
        'larger',
        'second',
        'link',
      }, options: CompileOptions(target: target, optimizations: optimizations));
      await expectRuns(executable, output: '616686296\n');
    });
  }
}
