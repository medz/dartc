@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  setUpAll(setUpFixtures);
  for (final (name, bodies, answers) in [
    (
      'arguments',
      {'mixed', 'lanes', 'turned'},
      [
        '312\n43\n15.0\n9 10 1 2 3 4 5 6\n16\n',
        '288\n45\n13.0\n9 9 10 1 2 3 4 5\n15\n',
      ],
    ),
    (
      'roots',
      {'frame', 'field', 'captured', 'many', 'caught', 'make'},
      ['45\n45\n45\n210\n45\n', '55\n55\n55\n231\n55\n'],
    ),
    (
      'initializers',
      {'main'},
      [
        '5\n9\n9\n5\n3\n6\n88\n1\n7\n8\n2\n2\n2\n3\n0\n18\n-1\n',
        '5\n9\n9\n5\n4\n8\n110\n5\n5\n6\n4\n4\n4\n5\n1\n18\n1\n-1\n',
      ],
    ),
    (
      'parts',
      {'main', 'joined'},
      [
        '63\n-9223372036854775808|0|9223372036854775807\n',
        '60\n-9223372036854775807|1|9223372036854775806\n',
      ],
    ),
    ('hashes', {'main', 'copied'}, ['11\n11\n', '10\n11\n']),
    (
      'slices',
      {'main', 'ranges'},
      [
        'null\n48\n-1\n2\n1\n2\n3\n4\n5\n6\n',
        '0\n55296\n49\n-1\n2\n1\n2\n3\n4\n5\n6\n',
      ],
    ),
    (
      'words',
      {'effects', 'identity', 'shorted', 'main'},
      [
        '1\n水𝄞0\nnull\nfalse\ntype\nmark(0)\nø\ntrue\nnull\n1.25\n𝄞�|�\n',
        '水𝄞1\n2\nnull\nfalse\ntype\nmark(1)\nø\ntrue\nnull\n1.25\n𝄞�|�\n',
      ],
    ),
    (
      'records',
      {'made', 'text', 'swap', 'wide', 'main'},
      [
        '15\n3.5 null 8.0 n8 8\n2 1\n1.75\n7\n6 5 21.5\n',
        '17\n4.0 8 9.0 n9 0.5\n1 2\n2.0\n8\n7 6 28.5\n',
      ],
    ),
    (
      'numbers',
      {'main'},
      [
        '2\n'
            'null\n'
            'null\n'
            '0.25\n'
            '0 null null null\n'
            '1 false 7 int 8\n'
            '2 false 2.5 double -2.5\n'
            'null false str string 3\n'
            'null true true bool false\n'
            'null true Box(5 null 5 null null) object\n'
            '9.0 true Box(6 null 6 null null) object\n'
            '10.5 true Box(7 null 7 null null) object\n'
            '3\n'
            '3.5\n'
            '3.0\n'
            '4.5\n'
            '5\n'
            '4\n'
            'null\n'
            'null\n'
            'Box(null null null null null)\n'
            'true\n'
            'Box(null null null null 9)\n'
            '0 null\n'
            '2.5 false\n'
            'null true\n'
            'true\n'
            '7\n'
            'true\n'
            'true\n'
            'true\n'
            'true\n'
            'true\n'
            'true\n'
            'false\n'
            '2\n'
            '1\n'
            '3 0.75\n'
            '1.5 2.5 0 3\n'
            'true null false\n'
            '3\n'
            'null\n'
            'false\n'
            '1 0 81 512 3.0\n'
            '-3.5 3.0 56.25 0.005524271728019903 2.7386127875258306\n',
        'null\n'
            '3\n'
            '1.0\n'
            '0.4\n'
            '0 null null null\n'
            '1 false 7 int 8\n'
            '2 false 2.5 double -2.5\n'
            'null false str string 3\n'
            'null true true bool false\n'
            'null true Box(5 null 5 null null) object\n'
            '9.0 true Box(6 null 6 null null) object\n'
            '10.5 true Box(7 null 7 null null) object\n'
            '3\n'
            '3.5\n'
            '4.0\n'
            '4.5\n'
            '5\n'
            '5\n'
            'null\n'
            'null\n'
            'Box(1 false null null null)\n'
            'true\n'
            'Box(1 false null null 9)\n'
            '1 null\n'
            '2.5 false\n'
            'null true\n'
            'false\n'
            '2.5\n'
            'true\n'
            'false\n'
            'false\n'
            'false\n'
            'true\n'
            'true\n'
            'true\n'
            '0\n'
            '1\n'
            '4 1.0\n'
            '1.5 2.5 1 3\n'
            'true null false\n'
            '3\n'
            'false\n'
            'null\n'
            '2 1 100 1024 3.1622776601683795\n'
            '-3.5 3.0 56.25 0.005524271728019903 2.7386127875258306\n',
      ],
    ),
    (
      'cases',
      {'color', 'number', 'jump', 'word', 'area', 'once', 'guarded', 'main'},
      [
        '7 3 9\n'
            '5\n'
            'null\n'
            '3 4\n'
            '1 2 3 3 3\n'
            '10 20 20 70 5 -1 -1\n'
            '7 6 107 7\n'
            'ab ab c long dddd other\n'
            '9 12 0 1003 7\n'
            'v 1 1\n'
            '-1 5\n'
            '105 205 300 400\n'
            '4 n3\n'
            '2 3\n'
            '3 2.5\n'
            'hit\n'
            'z 2\n'
            '3 8\n'
            'two\n'
            'i 3\n'
            '0\n'
            '1\n'
            '1\n'
            '2\n'
            '3\n'
            '5\n'
            '8\n'
            '13\n'
            '1\n'
            'before after\n',
        '8 3 9\n'
            '5\n'
            'null\n'
            '4 4\n'
            '1 2 3 3 3\n'
            '10 20 20 70 5 -1 -1\n'
            '7 6 107 7\n'
            'ab ab c long dddd other\n'
            '16 12 0 1003 7\n'
            'v 1 1\n'
            '-1 5\n'
            '105 205 300 400\n'
            '5 n4\n'
            '2 3\n'
            '4 2.5\n'
            'hit\n'
            'w 4\n'
            '4 8\n'
            'two\n'
            'i 4\n'
            '0\n'
            '1\n'
            '1\n'
            '2\n'
            '3\n'
            '5\n'
            '8\n'
            '13\n'
            '1\n'
            'before after\n',
      ],
    ),
    (
      'globals',
      {'churn', 'sum', 'step', 'main'},
      [
        '3 1.5 start null 2 null text null true null\n'
            '3 start0 start0 2.5 7 0 true false false\n'
            '0\n'
            '3 21 3 21\n'
            '5 21\n'
            '0\n'
            '8\n'
            'lazy 3 lazy 3 213\n'
            '4 5 299 7 2.5 1one\n'
            '0x 299 0.5\n'
            '1 4\n'
            '1\n'
            '1 2\n'
            '0\n'
            'true\n'
            'false\n'
            '0 1 9 1 9 2\n'
            '4 0\n'
            '5\n'
            '4 15.0 4.0\n'
            '11\n',
        '3 1.5 start null 2 null text null true null\n'
            '4 start1 start1 2.5 7 1 true false false\n'
            '0\n'
            '3 21 3 21\n'
            '5 21\n'
            '1\n'
            '8\n'
            'lazy 3 lazy 3 213\n'
            '4 5 299 7 2.5 1one\n'
            '1x 299 0.5\n'
            '1 4\n'
            '1\n'
            '1 2\n'
            '1\n'
            'true\n'
            'false\n'
            '0 1 9 1 9 2\n'
            '4 1\n'
            '5\n'
            '5 15.0 4.0\n'
            '11\n',
      ],
    ),
    (
      'late',
      {'sum', 'main'},
      [
        '0\n'
            '2 2 1\n'
            '7\n'
            'once\n'
            'null\n'
            'null\n'
            '1.0\n'
            '1 1p true\n'
            '11\n'
            '4\n'
            '0\n'
            'null\n'
            '0.5\n'
            '15 11 21 8\n'
            'none\n'
            'a\n',
        '0\n'
            '4 4 1\n'
            '8\n'
            'once\n'
            'null\n'
            'null\n'
            '2.0\n'
            '1 1p true\n'
            '11\n'
            '4\n'
            '0\n'
            'null\n'
            '1.5\n'
            '11 21 21 9\n'
            'some\n'
            'b\n',
      ],
    ),
    (
      'extensions',
      {'find', 'main'},
      [
        '6 5 23 110 6 1 1\n'
            'a3! true\n'
            'none\n'
            '7 4\n'
            'null null\n'
            '9 8\n'
            '10\n'
            '11\n'
            '22 -11 13 22\n'
            '12 13\n'
            '38\n'
            'null\n'
            '2\n'
            '3 2 2.5 3 x\n'
            '7 8 false 21 false true 100\n'
            '3 1 4 8\n'
            'true true true 8 7\n'
            '3 null true\n'
            '14.0 7.0 4.5 3\n'
            't3 t3 3 2.5\n'
            '25 5 6\n'
            '49\n'
            '0 3\n'
            '3 4\n'
            'null\n'
            'small 7\n',
        '8 6 24 001 8 1 1\n'
            'a4! true\n'
            'some\n'
            '8 4\n'
            '5 5\n'
            '9 8\n'
            '10\n'
            '11\n'
            '22 -11 13 22\n'
            '12 13\n'
            '38\n'
            '39\n'
            '39\n'
            '4 2 2.5 4 x\n'
            '8 9 false 24 false true 100\n'
            '4 1 4 9\n'
            'true true true 9 8\n'
            '4 null true\n'
            '18.0 9.0 5.5 4\n'
            't4 t4 4 2.5\n'
            '25 5 6\n'
            '49\n'
            '0 4\n'
            '4 5\n'
            '4\n'
            'big 8\n',
      ],
    ),
    (
      'general_records',
      {'find', 'main'},
      [
        '(1, name: zero) int 1 named zero\n'
            '(1, 2.5) int 1 double 2.5\n'
            '() empty\n'
            'text other text\n'
            '(x: 1, y: 3)\n'
            '1\n'
            'true false true false true (1, n1)\n'
            'true false true true true (Eq0, 1)\n'
            'true false 0.5\n'
            'true\n'
            'true false true true true 0.5\n'
            '(0, (1, in), null) nested 1 null\n'
            'null true true\n'
            '(9, nine)\n'
            '(55, 89)\n'
            'c (0, b) 3\n'
            'null null null\n'
            '(6, s: six)\n'
            '1 0 2\n'
            'none\n'
            '(1, name: (c, 2.5)) c true\n'
            '[true, false, true, false]\n'
            'true (0, up)\n',
        '(1, name: zero) int 1 named zero\n'
            '(1, 2.5) int 1 double 2.5\n'
            '() empty\n'
            'text other text\n'
            '(x: 2, y: 3)\n'
            '2\n'
            'true false true true true (1, n1)\n'
            'true false true true true (Eq1, 1)\n'
            'true false 1.5\n'
            'false\n'
            'true false true true true 1.5\n'
            '(1, (2, in), null) nested 2 null\n'
            'n1 true false\n'
            '(9, nine)\n'
            '(55, 89)\n'
            'c (1, b) 3\n'
            '(4, s: null) null 4\n'
            '(4, s: null)\n'
            '2 1 3\n'
            '(1, 2)\n'
            '(1, name: (c, 2.5)) c true\n'
            '[true, false, true, false]\n'
            'true (1, up)\n',
      ],
    ),
  ]) {
    final source = File('test/values/$name.dart').absolute;
    test(
      '$name survives collection with and without MIR simplification',
      () async {
        for (final simplify in [true, false]) {
          final exe = await build(
            source.path,
            options: CompileOptions(
              target: target,
              optimizations: {
                for (final opt in Optimization.values)
                  if (simplify || opt != Optimization.simplifyMir) opt,
              },
              collectsAlways: true,
            ),
            contract: SsaExecutableContract(
              requiredBodies: {
                for (final body in bodies)
                  (library: source.uri.toString(), name: body),
              },
            ),
          );
          await _check(exe, answers);
        }
      },
    );
    test('$name runs through the default and strict commands', () async {
      final dir = await Directory.systemTemp.createTemp('dartc-values-');
      addTearDown(() => dir.delete(recursive: true));
      final exe = '${dir.path}/value';
      for (final strict in [false, true]) {
        final result = await command([
          source.path,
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
        await _check(exe, answers);
      }
    });
  }
}

Future<void> _check(String exe, List<String> answers) async {
  for (final (n, answer) in answers.indexed) {
    final result = await runTestProgram(exe, arguments: List.filled(n, 'x'));
    expect(result, (exitCode: 0, stdout: answer, stderr: ''));
  }
}
