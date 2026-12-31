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
  final programs = [
    for (final directory in [
      'test/programs',
      'pub/dartc_libraries/test/programs',
      if (target.system == .windows) 'test/windows',
    ])
      for (final file in Directory(directory).listSync())
        if (file.path.endsWith('.dart')) file.path,
  ]..sort();
  for (final path in programs) {
    final output = File(path.replaceFirst(RegExp(r'dart$'), 'out'));
    test(Uri.file(path).pathSegments.last, () async {
      final expected = output.existsSync() ? output.readAsStringSync() : '';
      Future<void> check(bool optimize) async {
        final executable = await build(
          path,
          options: CompileOptions(
            target: target,
            enableAsserts: true,
            optimize: optimize,
          ),
        );
        await expectRuns(executable, output: expected);
      }

      await (check(true), check(false)).wait;
    });
  }

  // Its package goes through `dart:ffi` there.
  for (final name in ['heapless', 'memory']) {
    test('$name works alike without dartc', () async {
      final output = File('test/programs/$name.out');
      final run = await Process.run(Platform.resolvedExecutable, [
        '--enable-asserts',
        'test/programs/$name.dart',
      ]);
      final printed = (run.stdout as String).replaceAll('\r\n', '\n');
      expect(
        (run.exitCode, printed, run.stderr),
        (0, output.existsSync() ? output.readAsStringSync() : '', ''),
      );
    });
  }
}
