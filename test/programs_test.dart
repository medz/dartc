library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Programs where dartc decides differently from the official `dart`, and
/// regressions found by fuzzing. Each prints what its `.out` file holds.
void main() {
  setUpAll(setUpFixtures);
  final programs = [
    for (final file in Directory('test/programs').listSync())
      if (file.path.endsWith('.dart')) file.path,
  ]..sort();
  for (final path in programs) {
    final output = File(path.replaceFirst(RegExp(r'dart$'), 'out'));
    test(
      Uri.file(path).pathSegments.last,
      () => buildAndRun(path, output: output.readAsStringSync()),
    );
  }
}
