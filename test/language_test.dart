@Tags(['native', 'shared'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

// See language/README.md for the caller, rule and allowed choices in each case.
void main() {
  for (final optimize in [true, false]) {
    group('MIR optimization $optimize', () {
      test('fields, throws, casts and record identity', () async {
        final exe = await _compile('records', optimize);
        for (final (args, result, cast) in [
          (<String>[], '7', '0'),
          (['throw'], '1', '-1'),
        ]) {
          final run = await runTestProgram(exe, arguments: args);
          if (run == null) continue;
          expect((run.exitCode, run.stderr), (0, ''));
          // Only the last pair has the same shape and identical fields.
          final prefix =
              '$result\n12\n$cast\ntrue\nfalse\nfalse\nfalse\nfalse\n';
          expect(run.stdout, isIn(['${prefix}true\n', '${prefix}false\n']));
        }
      });

      // A parameter is covariant for all calls of a member if it is in any
      // [superinterface](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L2586-L2621)
      // of the class, though the class that declares the member has none.
      test('inherited members check what their interfaces promise', () async {
        final exe = await _compile('covariance', optimize);
        const taken = '[2, 2, -1, 8, 1, 3]\n[2, 2, 6, 6]\n';
        await expectResult(exe, (
          exitCode: 0,
          stdout:
              '$taken$taken[2, 3, [a], [b]]\n[]\n'
              '[true, false]\n[true, true]\n[false, true, true, true]\n'
              '[true, false]\n',
          stderr: '',
        ));
      });

      // A class that is `Object` with one mixin is a
      // [mixin class](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/3.0/class-modifiers/feature-specification.md#L842-L848)
      // too, and has the members of that mixin where it is mixed in.
      test('mixin classes bring the members of their mixins', () async {
        final exe = await _compile('mixin_classes', optimize);
        await expectResult(exe, (
          exitCode: 0,
          stdout:
              '[42, 2, first int, [3], int, true int]\n'
              '[42, 2, first List<Map<String, int>>, [[{a: 1}]], '
              'List<Map<String, int>>, true, true, false, true, true]\n'
              '[43, 44, 42, 84, 43]\n'
              '[84, label, true, true]\n'
              'TypeError\n',
          stderr: '',
        ));
      });

      // [`==` with null](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L16463-L16467)
      // asks what `identical` does. A variable is true only where the condition
      // that it keeps was, so what was assigned there can be read.
      test('conditions tell the same when a variable keeps them', () async {
        final exe = await _compile('conditions', optimize);
        await expectResult(exe, (
          exitCode: 0,
          stdout: '[null, null, THREE]\n[-1.0, -1.0, 3.0]\n[-1, 4, -1, 4]\n',
          stderr: '',
        ));
      });

      // An object with a method `call` gives that where a
      // [function](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/resources/type-system/inference.md#L1186-L1221)
      // is wanted, and a type variable can stand for a function that takes more
      // than its bound says.
      test('objects and type variables stand for functions', () async {
        final exe = await _compile('call_objects', optimize);
        await expectResult(exe, (
          exitCode: 0,
          stdout:
              '[(true, -), (false, b), (true, -)]\n[true, true, true]\nm\n'
              'sub\n3\nsub\n{1: a}\n{1: a}\nw\n[1, 2, 3]\n[4, 5, 6]\n'
              '[x, 7]\n1.5\nTypeError\n24 and 42\nx-42\n3\n12\n13\n',
          stderr: '',
        ));
      });

      // Whichever read of a late variable comes first evaluates the whole
      // initializer, whose loops have [a new variable each time](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L18471-L18509).
      test('loops can give late variables their values', () async {
        final exe = await _compile('late_loops', optimize);
        await expectResult(exe, (
          exitCode: 0,
          stdout: '[0, 1, 4]\n[0, 1, 4]\n[0, 1, 2]\n[0, 1, 2]\n[1, 12]\n[1, 12]\n7\n7\n',
          stderr: '',
        ));
      });

      // An object can have narrower type arguments than its static type says,
      // and so take [less than that](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L13360-L13374)
      // for the parameters of a function that it gives. A call of that function
      // tests the arguments. Nothing else gets it as what it is not.
      test('functions that take less than their type says', () async {
        final exe = await _compile('contravariance', optimize);
        await expectResult(exe, (
          exitCode: 0,
          stdout:
              'call 2\n'
              'call of an element 2\n'
              'call of a result 2\n'
              'call after null 2\n'
              'call in parentheses 2\n'
              'call after a call 4\n'
              'call of an operator 4\n'
              'call of an object 2\n'
              'object refused\n'
              'call without a receiver 4\n'
              'without a receiver refused\n'
              'call with a double refused\n'
              'covariant 1\n'
              'argument refused\n'
              'named argument refused\n'
              'result refused\n'
              'element refused\n'
              'argument of an object refused\n'
              'constructor refused\n'
              'list refused\n'
              'generic refused\n'
              'yield refused\n'
              'library refused\n'
              'conditional refused\n'
              'if null refused\n'
              'pattern refused\n'
              'tear-off refused\n'
              'type test refused\n',
          stderr: '',
        ));
      });

      // [For](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L18471-L18509),
      // [while and do](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L18698-L18773):
      // a continue still runs the updates or a do loop's test, a break skips
      // them, and an empty condition is true.
      test('loops carry variables to the next test', () async {
        final exe = await _compile('loops', optimize);
        await expectResult(exe, (
          exitCode: 0,
          stdout: '55\n25\n5\n-1\n5\n1\n127\n28\n51\n',
          stderr: '',
        ));
      });

      // [Break](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L19554-L19581)
      // and [continue](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L19584-L19615)
      // go to the statement their label names, or else to the innermost
      // one. Each number below is one function of jumps.dart.
      test('jumps leave the statement they name', () async {
        final exe = await _compile('jumps', optimize);
        for (final (n, lines) in [
          (
            '27',
            '111 6 30 243 27 5943 54 1 48014 351 1372 378 55711 3 -12 2552 4',
          ),
          ('7', '16 3 9 19 7 63 14 1 22007 21 1022 28 28007 1 -12 512 2'),
          ('1', '0 2 3 1 1 1 2 1 1001 0 1 1 1001 1 -12 2 2'),
          ('0', '0 1 3 1 0 0 0 0 0 0 0 0 0 1 -12 0 1'),
        ]) {
          await expectResult(
            exe,
            (
              exitCode: 0,
              stdout: '${lines.replaceAll(' ', '\n')}\n',
              stderr: '',
            ),
            arguments: [n],
            reason: n,
          );
        }
      });

      // [~/ truncates](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/num.dart#L161-L172) and
      // [% is never negative](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/num.dart#L132-L152), whatever a
      // test before them shows about the sign.
      test('division follows the sign', () async {
        final exe = await _compile('signs', optimize);
        for (final (n, lines) in [
          (
            '-9223372036854775808',
            '-1 -1 6148914691236517874 7 6148914691236517874 -3439820826636839128 -18014398509481984 0 2 6,1317624576693539401,0,1',
          ),
          (
            '-9',
            '-1 -1 -2999 7 -2999 -3937176761643359873 0 0 1 5,1,9223372036854775799,0',
          ),
          (
            '-2',
            '-1 -1 3 7 3 -7975732096329419834 0 0 2 5,0,9223372036854775806,0',
          ),
          (
            '-1',
            '-1 4 4 4 4 -5841185616474087737 0 0 2 6,0,9223372036854775807,0',
          ),
          ('0', '-1 0 0 0 0 5783551210217936680 0 0 5 0,0,0,0'),
          ('1', '1 1 -1 1 1 -8927736523744783767 0 0 2 1,0,1,0'),
          ('9', '3004 3004 -1 3004 3007 7614998695134039985 18 19 1 2,-1,9,0'),
          (
            '27',
            '9002 9002 7 9002 9011 5941527465327916355 36 111 1 6,-3,27,0',
          ),
        ]) {
          await expectResult(
            exe,
            (
              exitCode: 0,
              stdout: '${lines.replaceAll(' ', '\n')}\n',
              stderr: '',
            ),
            arguments: [n],
            reason: n,
          );
        }
      });

      test('calls keep arguments, effects and identity', () async {
        final exe = await _compile('calls', optimize);
        for (final n in [0, 1, 4, 5, 17]) {
          await expectResult(
            exe,
            (exitCode: 0, stdout: '${_calls(n).join('\n')}\n', stderr: ''),
            arguments: List.filled(n, 'x'),
            reason: '$n arguments',
          );
        }
      });

      test('dartc reports an uncaught marker', () async {
        final exe = await _compile('uncaught', optimize);
        final run = await runTestProgram(exe, arguments: ['x']);
        if (run == null) return;
        expect((run.exitCode, run.stdout), (1, ''));
        expect(run.stderr, contains('marker(1)'));
      });

      test('assertions are evaluated only when they are enabled', () async {
        final source = File('test/language/asserts.dart').absolute.path;
        final [unchecked, checked] = [
          for (final checks in [false, true])
            await build(
              source,
              options: CompileOptions(
                target: target,
                optimize: optimize,
                enableAsserts: checks,
              ),
            ),
        ];
        await expectRuns(unchecked, output: '0\n0\n');
        await expectRuns(checked, output: '1\n4\n');
        final failed = await runTestProgram(checked, arguments: ['x']);
        if (failed == null) return;
        expect((failed.exitCode, failed.stdout), (1, '1\n'));
        expect(failed.stderr, contains('message 3'));
      });

      // [Try](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L19224-L19288):
      // the first clause whose type the object has runs, then the finally
      // block, and what that leaves alone goes on.
      test('throws reach the first clause that accepts them', () async {
        final exe = await _compile('throws', optimize);
        final run = await runTestProgram(exe);
        if (run == null) return;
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
        final exe = await _compile('traces', optimize);
        await expectResult(exe, (
          exitCode: 0,
          stdout:
              'bottom true\nnull\ntrue\nfalse\ntrue\ntrue\nfalse\ntrue\ntrue\n'
              'fault 4 given given\ntrue\n',
          stderr: '',
        ));
        await expectResult(
          exe,
          (exitCode: 0, stdout: 'bottom\n', stderr: ''),
          arguments: ['value'],
        );
        final shown = await runTestProgram(exe, arguments: ['trace']);
        if (shown == null) return;
        expect((shown.exitCode, shown.stderr), (0, ''));
        // A function that was inlined is not in it.
        expect(
          shown.stdout,
          matches(
            r'^bottom\n#0 dig \(\S+\)\n(#. \w+ \(\S+\)\n)*#. main \(\S+\)\n',
          ),
        );
      });

      test('a program ends with the exit code that it set', () async {
        final exe = await _compile('exits', optimize);
        for (final arguments in [
          <String>[],
          ['x', 'y'],
        ]) {
          final run = await runTestProgram(exe, arguments: arguments);
          if (run == null) continue;
          expect(run.exitCode, arguments.length);
        }
      });

      test('an untyped catch gives the object thrown', () async {
        final exe = await _compile('marker', optimize);
        await expectResult(
          exe,
          (exitCode: 0, stdout: '1\nmarker(1)\n1\n', stderr: ''),
          arguments: ['x'],
        );
      });

      // The library reads the values of a map whose type arguments are those
      // of the code that reads them, and the program has only one such map.
      // [Spread elements](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L11067)
      test('a map of the elements of maps with other types', () async {
        final exe = await _compile('map_spreads', optimize);
        final run = await runTestProgram(exe);
        if (run == null) return;
        expect(
          (run.exitCode, run.stdout, run.stderr),
          (0, '{1: 2, 3: three}\n', ''),
        );
      });

      // The elements of a dynamic value are dynamic, and so are all of them.
      // [Spread elements](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L11067)
      test('a set and a map with elements of a dynamic value', () async {
        final exe = await _compile('dynamic_spreads', optimize);
        final run = await runTestProgram(exe);
        if (run == null) return;
        expect((run.exitCode, run.stderr), (0, ''));
        expect(
          run.stdout,
          '{1: 2, 3: three}\n'
          '{1: 2, 3: three, four: 4.5}\n'
          'false\n'
          '{b, 1, 2.5}\n',
        );
      });

      test('hash membership, stable iteration and linked order', () async {
        final exe = await _compile('collections', optimize);
        final run = await runTestProgram(exe);
        if (run == null) return;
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

/// Builds the program called [name] in `language/`.
Future<String> _compile(String name, bool optimize) => buildByCommand(
  'test/language/$name.dart',
  flags: [if (!optimize) '--no-optimize'],
);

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
