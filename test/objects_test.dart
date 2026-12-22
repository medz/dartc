@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Each program prints what its `.out` file holds, also when every allocation
/// collects and when MIR stays as the front end made it.
void main() {
  setUpAll(setUpFixtures);
  final programs = [
    for (final directory in ['objects', 'suspension'])
      for (final file in Directory('test/$directory').listSync())
        if (file.path.endsWith('.dart')) file.absolute.path,
  ]..sort();
  for (final path in programs) {
    final name = path.split('/').last;
    test(name, () async {
      final expected = File(path.replaceFirst(RegExp(r'\.dart$'), '.out'))
          .readAsStringSync();
      for (final simplify in [true, false]) {
        final program = await build(
          path,
          options: CompileOptions(
            target: target,
            optimizations: {
              for (final o in Optimization.values)
                if (simplify || o != .simplifyMir) o,
            },
            collectsAlways: true,
          ),
        );
        await expectRuns(program, output: expected);
      }
    });
  }
}
