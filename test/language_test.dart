@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

// See language/README.md for the caller, rule and allowed choices in each case.
void main() {
  setUpAll(setUpFixtures);
  for (final optimize in [true, false]) {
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

        // [Break](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19552-L19579)
        // and [continue](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19582-L19613)
        // go to the statement their label names, or else to the innermost
        // one. Each number below is one function of jumps.dart.
        test('jumps leave the statement they name, strict $strict', () async {
          final exe = await _compile('jumps', strict, optimize);
          for (final (n, lines) in [
            (
              '27',
              '111 6 30 243 27 5943 54 1 48014 351 1372 378 55711 3 -12 2552 4',
            ),
            ('7', '16 3 9 19 7 63 14 1 22007 21 1022 28 28007 1 -12 512 2'),
            ('1', '0 2 3 1 1 1 2 1 1001 0 1 1 1001 1 -12 2 2'),
            ('0', '0 1 3 1 0 0 0 0 0 0 0 0 0 1 -12 0 1'),
          ]) {
            expect(await runTestProgram(exe, arguments: [n]), (
              exitCode: 0,
              stdout: '${lines.replaceAll(' ', '\n')}\n',
              stderr: '',
            ), reason: n);
          }
        });

        // [~/ truncates](../src/sdk/std/lib/core/num.dart#L161-L172) and
        // [% is never negative](../src/sdk/std/lib/core/num.dart#L132-L152), whatever a
        // test before them shows about the sign.
        test('division follows the sign, strict $strict', () async {
          final exe = await _compile('signs', strict, optimize);
          for (final (n, lines) in [
            (
              '-9223372036854775808',
              '-1 -1 6148914691236517874 7 6148914691236517874 -3439820826636839128 -18014398509481984 0',
            ),
            ('-9', '-1 -1 -2999 7 -2999 -3937176761643359873 0 0'),
            ('-2', '-1 -1 3 7 3 -7975732096329419834 0 0'),
            ('-1', '-1 4 4 4 4 -5841185616474087737 0 0'),
            ('0', '-1 0 0 0 0 5783551210217936680 0 0'),
            ('1', '1 1 -1 1 1 -8927736523744783767 0 0'),
            ('9', '3004 3004 -1 3004 3007 7614998695134039985 18 19'),
            ('27', '9002 9002 7 9002 9011 5941527465327916355 36 111'),
          ]) {
            expect(await runTestProgram(exe, arguments: [n]), (
              exitCode: 0,
              stdout: '${lines.replaceAll(' ', '\n')}\n',
              stderr: '',
            ), reason: n);
          }
        });

        test(
          'calls keep arguments, effects and identity, strict $strict',
          () async {
            final exe = await _compile('calls', strict, optimize);
            for (final n in [0, 1, 4, 5, 17]) {
              expect(
                await runTestProgram(exe, arguments: List.filled(n, 'x')),
                (exitCode: 0, stdout: '${_calls(n).join('\n')}\n', stderr: ''),
                reason: '$n arguments',
              );
            }
          },
        );

        test('dartc reports an uncaught marker, strict $strict', () async {
          final exe = await _compile('uncaught', strict, optimize);
          final run = (await runTestProgram(exe, arguments: ['x']))!;
          expect((run.exitCode, run.stdout), (1, ''));
          expect(run.stderr, contains('marker(1)'));
        });
      }

      test('assertions are evaluated only when they are enabled', () async {
        final source = File('test/language/asserts.dart').absolute.path;
        final [unchecked, checked] = [
          for (final checks in [false, true])
            await build(
              source,
              options: CompileOptions(
                target: target,
                optimizations: {
                  for (final o in Optimization.values)
                    if (optimize || o != Optimization.simplifyMir) o,
                },
                checksAssertions: checks,
              ),
            ),
        ];
        await expectRuns(unchecked, output: '0\n0\n');
        await expectRuns(checked, output: '1\n4\n');
        final failed = (await runTestProgram(checked, arguments: ['x']))!;
        expect((failed.exitCode, failed.stdout), (1, '1\n'));
        expect(failed.stderr, contains('message 3'));
      });

      // [Try](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L19222-L19286):
      // the first clause whose type the object has runs, then the finally
      // block, and what that leaves alone goes on.
      test('throws reach the first clause that accepts them', () async {
        final exe = await _compile('throws', true, optimize);
        final run = (await runTestProgram(exe))!;
        expect(run.exitCode, 1);
        expect(run.stderr, 'Unhandled exception:\nProblem 9: last\n');
        expect(run.stdout.trim().split('\n'), [
          ...['special 1', 'problem 2 two', 'exception', 'error'],
          ...['int 7', 'string text', 'other 1.5', 'other true'],
          ...['13123412341234', '12341234123413', '1234123413', '1234100'],
          ...['1034123412341234', '1234123412341334', '-1234123412'],
          ...['11', 'rab5', '2', '11', '111 true', '5.25', '8', '-1', '-2'],
          ...['5', 'Problem 0: zero'],
        ]);
      });

      test('a throw comes with a stack trace that an Error keeps', () async {
        final exe = await _built('traces', optimize);
        expect(await runTestProgram(exe), (
          exitCode: 0,
          stdout:
              'bottom true\nnull\ntrue\nfalse\ntrue\ntrue\nfalse\ntrue\ntrue\n'
              'fault 4 given given\ntrue\n',
          stderr: '',
        ));
      });

      test('a program ends with the exit code that it set', () async {
        final exe = await _built('exits', optimize);
        for (final arguments in [
          <String>[],
          ['x', 'y'],
        ]) {
          final run = (await runTestProgram(exe, arguments: arguments))!;
          expect(run.exitCode, arguments.length);
        }
      });

      test('an untyped catch gives the object thrown', () async {
        final exe = await _built('marker', optimize);
        expect(await runTestProgram(exe, arguments: ['x']), (
          exitCode: 0,
          stdout: '1\nmarker(1)\n1\n',
          stderr: '',
        ));
      });

      test('hash membership, stable iteration and linked order', () async {
        final exe = await _built('collections', optimize);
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

/// Builds a program that `pub/` supports.
Future<String> _compile(String name, bool strict, bool optimize) =>
    _built(name, optimize, [if (strict) '--only-ssa'], .ssa);

/// Builds the program called [name] in `language/`, with [backend] if given.
Future<String> _built(
  String name,
  bool optimize, [
  List<String> options = const [],
  Backend? backend,
]) async {
  final dir = Directory.systemTemp.createTempSync('dartc-language-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final exe = '${dir.path}/$name';
  final result = await command([
    'test/language/$name.dart',
    if (!optimize) '--no-simplify-mir',
    ...options,
    '--report-backend',
    '-o',
    exe,
  ]);
  expect((result.code, result.errors), (0, ''));
  if (backend != null) {
    expect(result.output, startsWith('backend=${backend.name} '));
  }
  return exe;
}

/// What each call prints with [n] arguments. Argument effects append 2 then 1
/// in source order, the callee appends 6 for null or 7 from the object.
/// Matching by name puts 1 in the tens.
List<int> _calls(int n) {
  final last = n == 0 ? 6 : 7;
  return [
    1000 * n + 3335 + last,
    3210 + last,
    1000 * n + 7335 + last,
    7210 + last,
    101 * n + 41,
    n + 3,
    2 * n + 4,
    5 * n + 8,
    n < 2 ? n + 100 : n + 3,
    n == 0 ? 190 : n + 50,
    n + 400,
    n + 401,
    1,
    n == 0 ? 1 : 0,
    n == 0 ? 112 : 2 * n + 1,
    1,
    13 * (n + 1),
    n + 42,
    n * (n + 1) ~/ 2,
    (n - (1 << 62) - (1 << 62)) % 1000000007,
    _prefixes(n),
    _runningSum(n),
    n == 0 ? 1 : 0,
  ];
}

// A group and its tail must expose every low word to the sum. Start
// outside the mask and compute each residue in unbounded arithmetic.
int _prefixes(int n) {
  var h = BigInt.from(-9223372036854775807);
  var sum = 0;
  for (var i = 0; i < n; i++) {
    h = (h * BigInt.from(37) + BigInt.from(1 - 13 * i)) % BigInt.from(4096);
    sum += h.toInt();
  }
  return sum + h.toInt();
}

// The first difference depends on the loop counter. Compute the
// residues directly for both the scalar and grouped native bodies.
int _runningSum(int n) {
  var x = 17, total = 0;
  for (var i = 0; i < n; i++) {
    x = (31 * x + i) % 256;
    total += x;
  }
  return x + total;
}
