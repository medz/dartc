@Tags(['native'])
library;

import 'dart:io';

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

  test('a walk stops changing at the end of its list', () async {
    for (final optimizations in [
      const <Optimization>{},
      const {...Optimization.values},
    ]) {
      final exe = await build(
        'test/iteration/walk.dart',
        options: CompileOptions(target: target, optimizations: optimizations),
      );
      for (final (length, trips, result) in [
        ('5', '3', 12),
        ('5', '5', 15),
        ('5', '100', 15),
        ('0', '10', 0),
        ('3', '0', 0),
        ('1000', '1000', 500500),
      ]) {
        expect(await runTestProgram(exe, arguments: [length, trips]), (
          exitCode: 0,
          stdout: '$result\n',
          stderr: '',
        ), reason: '$length $trips, $optimizations');
      }
    }
  });

  test('loops leave through break, continue and labels', () async {
    const path = 'test/iteration/jumps.dart';
    final work = Directory.systemTemp.createTempSync('dartc-jumps-');
    addTearDown(() => work.deleteSync(recursive: true));
    final label = target.label.replaceAll('_', '-');
    final programs = <String>[
      for (final strict in [false, true])
        await () async {
          final program = '${work.path}/${strict ? 'strict' : 'default'}';
          final built = await command([
            path,
            if (strict) '--only-ssa',
            '--report-backend',
            '-o',
            program,
          ]);
          expect(built, (
            code: 0,
            output: 'backend=ssa target=$label\n',
            errors: '',
          ));
          return program;
        }(),
      for (final optimizations in [
        const <Optimization>{},
        const {...Optimization.values},
      ])
        await build(
          path,
          options: CompileOptions(target: target, optimizations: optimizations),
        ),
    ];
    // Each line is one function of jumps.dart, as the official dart prints.
    for (final (n, lines) in [
      ('27', '111 6 30 243 27 5943 54 1 48014 351 1372 378 55711 3 -12 2552 4'),
      ('7', '16 3 9 19 7 63 14 1 22007 21 1022 28 28007 1 -12 512 2'),
      ('1', '0 2 3 1 1 1 2 1 1001 0 1 1 1001 1 -12 2 2'),
      ('0', '0 1 3 1 0 0 0 0 0 0 0 0 0 1 -12 0 1'),
    ]) {
      for (final program in programs) {
        expect(await runTestProgram(program, arguments: [n]), (
          exitCode: 0,
          stdout: '${lines.replaceAll(' ', '\n')}\n',
          stderr: '',
        ), reason: '$program $n');
      }
    }
  });
}
