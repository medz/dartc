@Tags(['native', 'shared'])
library;

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  setUpAll(setUpFixtures);
  for (final program in ['sum', 'record_sum']) {
    test('$program preserves a parsed seed through a callback loop', () async {
      for (final simplifies in [false, true]) {
        final exe = await build(
          'bench/programs/$program.dart',
          options: CompileOptions(target: target, simplifies: simplifies),
        );
        // Iterate x := (31*x + i) mod 2^31, i = 0 through 3999999.
        for (final (seed, result) in [
          ('37', 1504830629),
          ('-1', 524854399),
          ('-9223372036854775808', 1511359616),
          ('0xffff', 2135532671),
        ]) {
          await expectResult(
            exe,
            (exitCode: 0, stdout: '$result\n', stderr: ''),
            arguments: [seed],
            reason: '$seed, simplifies: $simplifies',
          );
        }
      }
    });
  }

  test('a counted loop passes as often at the ends of the range', () async {
    for (final simplifies in [false, true]) {
      final exe = await build(
        'test/iteration/bounds.dart',
        options: CompileOptions(target: target, simplifies: simplifies),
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
        await expectResult(
          exe,
          (exitCode: 0, stdout: '$result\n', stderr: ''),
          arguments: [start, end],
          reason: '$start $end, simplifies: $simplifies',
        );
      }
    }
  });
}
