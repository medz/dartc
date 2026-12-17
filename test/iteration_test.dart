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
}
