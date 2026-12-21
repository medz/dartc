@Tags(['native'])
library;

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  setUpAll(setUpFixtures);
  for (final program in ['sum', 'record_sum']) {
    test('$program preserves a parsed seed through a callback loop', () async {
      for (final optimizations in [
        const <Optimization>{},
        const {...Optimization.values},
      ]) {
        final exe = await build(
          'bench/programs/$program.dart',
          options: CompileOptions(target: target, optimizations: optimizations),
        );
        // Iterate x := (31*x + i) mod 2^31, i = 0 through 3999999.
        for (final (seed, result) in [
          ('37', 1504830629),
          ('-1', 524854399),
          ('-9223372036854775808', 1511359616),
          ('0xffff', 2135532671),
        ]) {
          expect(await runTestProgram(exe, arguments: [seed]), (
            exitCode: 0,
            stdout: '$result\n',
            stderr: '',
          ), reason: '$seed, $optimizations');
        }
      }
    });
  }

  test('a counted loop passes as often at the ends of the range', () async {
    for (final optimizations in [
      const <Optimization>{},
      const {...Optimization.values},
    ]) {
      final exe = await build(
        'test/iteration/bounds.dart',
        options: CompileOptions(target: target, optimizations: optimizations),
      );
      for (final (start, end, result) in [
        ('5', '3', 1),
        ('-3', '2', 3906),
        ('9223372036854775804', '9223372036854775807', 156),
        ('-9223372036854775808', '-9223372036854775806', 31),
        ('0', '0', 1),
        ('-9223372036854775808', '-9223372036854775808', 1),
        ('9223372036854775807', '-9223372036854775808', 1),
        ('0', '100000', 174210),
      ]) {
        expect(await runTestProgram(exe, arguments: [start, end]), (
          exitCode: 0,
          stdout: '$result\n',
          stderr: '',
        ), reason: '$start $end, $optimizations');
      }
    }
  });

  // [For](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18469-L18507),
  // [while and do](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L18696-L18771):
  // a continue still runs the updates or a do loop's test, a break skips
  // them, and an empty condition is true.
  test('every loop form carries its variables to the next test', () async {
    for (final optimizations in [
      const <Optimization>{},
      const {...Optimization.values},
    ]) {
      final exe = await build(
        'test/iteration/loops.dart',
        options: CompileOptions(target: target, optimizations: optimizations),
      );
      expect(await runTestProgram(exe), (
        exitCode: 0,
        stdout: '55\n25\n5\n-1\n5\n1\n127\n28\n51\n',
        stderr: '',
      ), reason: '$optimizations');
    }
  });
}
