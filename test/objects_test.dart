@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Each program prints what its `.out` file holds, also when every allocation
/// collects and when nothing is optimized.
void main() {
  setUpAll(setUpFixtures);
  // Windows has no `snprintf` that a program finds by its name.
  const ofPosix = {'foreign.dart'};
  final programs = [
    for (final directory in ['objects', 'suspension'])
      for (final file in Directory('test/$directory').listSync())
        if (file.path.endsWith('.dart')) file.absolute.path,
  ]..sort();
  for (final path in programs) {
    final name = Uri.file(path).pathSegments.last;
    test(name, () async {
      final expected = File(path.replaceFirst(RegExp(r'\.dart$'), '.out'))
          .readAsStringSync();
      for (final optimizations in [
        const {...Optimization.values},
        const <Optimization>{},
      ]) {
        final program = await build(
          path,
          options: CompileOptions(
            target: target,
            optimizations: optimizations,
            collectsAlways: true,
          ),
        );
        await expectRuns(program, output: expected);
      }
      await expectRuns(await buildByCommand(path), output: expected);
    }, testOn: ofPosix.contains(name) ? '!windows' : null);
  }
}
