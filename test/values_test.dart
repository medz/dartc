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
        '3\n6\n88\n1\n7\n8\n2\n2\n2\n3\n0\n18\n-1\n',
        '4\n8\n110\n5\n5\n6\n4\n4\n4\n5\n1\n18\n1\n-1\n',
      ],
    ),
    (
      'slices',
      {'main', 'keep<integer,managed>', 'ranges'},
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
