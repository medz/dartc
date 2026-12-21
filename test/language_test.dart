@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

// See language/README.md for the caller, rule and allowed choices in each case.
void main() {
  setUpAll(setUpFixtures);
  for (final optimize in [true, false]) {
    final options = CompileOptions(
      target: target,
      optimizations: {if (optimize) ...Optimization.values},
    );
    group('MIR optimization $optimize', () {
      for (final strict in [false, true]) {
        test(
          'fields, throws, casts and record identity, strict $strict',
          () async {
            final exe = await _compile('records', strict, optimize);
            for (final (args, result, cast) in [
              (<String>[], '7', '0'),
              (['throw'], '1', '-1'),
            ]) {
              final run = (await runTestProgram(exe, arguments: args))!;
              expect((run.exitCode, run.stderr), (0, ''));
              // Only the last pair has the same shape and identical fields.
              final prefix =
                  '$result\n12\n$cast\ntrue\nfalse\nfalse\nfalse\nfalse\n';
              expect(run.stdout, isIn(['${prefix}true\n', '${prefix}false\n']));
            }
          },
        );

        // [For](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18469-L18507),
        // [while and do](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18696-L18771):
        // a continue still runs the updates or a do loop's test, a break skips
        // them, and an empty condition is true.
        test(
          'loops carry variables to the next test, strict $strict',
          () async {
            final exe = await _compile('loops', strict, optimize);
            expect(await runTestProgram(exe), (
              exitCode: 0,
              stdout: '55\n25\n5\n-1\n5\n1\n127\n28\n51\n',
              stderr: '',
            ));
          },
        );

        test('dartc reports an uncaught marker, strict $strict', () async {
          final exe = await _compile('uncaught', strict, optimize);
          final run = (await runTestProgram(exe, arguments: ['x']))!;
          expect((run.exitCode, run.stdout), (1, ''));
          expect(run.stderr, contains('marker(1)'));
        });
      }

      test('a mixed caller catches the object thrown by SSA', () async {
        final exe = await buildMixed(
          'test/language/marker.dart',
          {'delivered', 'fail'},
          calledFromLegacy: {'delivered', 'fail'},
          callsToLegacy: {('delivered', 'recover')},
          options: options,
        );
        expect(await runTestProgram(exe, arguments: ['x']), (
          exitCode: 0,
          stdout: '1\nmarker(1)\n1\n',
          stderr: '',
        ));
      });

      test('hash membership, stable iteration and linked order', () async {
        final exe = await buildMixed(
          'test/language/collections.dart',
          {'duplicates', 'hash'},
          calledFromLegacy: {'duplicates', 'hash'},
          callsToLegacy: {('duplicates', 'distinct')},
          options: options,
        );
        final run = (await runTestProgram(exe))!;
        expect((run.exitCode, run.stderr), (0, ''));
        final lines = run.stdout.split('\n');
        expect(lines.take(2), ['true', 'false']);
        expect(lines[2].split(','), unorderedEquals(['1', '2', '3']));
        expect(lines[3], lines[2]);
        expect(lines.skip(4), [
          '1',
          '3,1,2',
          '3,1,2',
          '30,11,20',
          '1,2,3',
          '1,2,3',
          '11,20,31',
          'true',
          '',
        ]);
      });
    });
  }
}

Future<String> _compile(String name, bool strict, bool optimize) async {
  final dir = Directory.systemTemp.createTempSync('dartc-language-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final exe = '${dir.path}/$name';
  final result = await command([
    'test/language/$name.dart',
    if (!optimize) '--no-simplify-mir',
    if (strict) '--only-ssa',
    '--report-backend',
    '-o',
    exe,
  ]);
  expect(result, (
    code: 0,
    output: 'backend=ssa target=${target.label.replaceAll('_', '-')}\n',
    errors: '',
  ));
  return exe;
}
