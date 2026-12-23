@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Programs where dartc decides differently from the official `dart`, and
/// regressions found by fuzzing. Each prints what its `.out` file holds. The
/// programs that state the contracts of the libraries with asserts print
/// nothing. Those of `test/windows` state what `dart:io` says about Windows.
void main() {
  setUpAll(setUpFixtures);
  final programs = [
    for (final directory in [
      'test/programs',
      'pub/dartc_libraries/test/programs',
      if (Platform.isWindows) 'test/windows',
    ])
      for (final file in Directory(directory).listSync())
        if (file.path.endsWith('.dart')) file.path,
  ]..sort();
  for (final path in programs) {
    final output = File(path.replaceFirst(RegExp(r'dart$'), 'out'));
    test(Uri.file(path).pathSegments.last, () async {
      final expected = output.existsSync() ? output.readAsStringSync() : '';
      for (final executable in [
        await buildByCommand(path, flags: ['--enable-asserts']),
        await build(
          path,
          options: CompileOptions(
            target: target,
            checksAssertions: true,
            optimizations: const {},
          ),
        ),
      ]) {
        await expectRuns(executable, output: expected);
      }
    });
  }
}
