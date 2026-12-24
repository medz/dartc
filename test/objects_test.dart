@Tags(['native', 'shared'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Each program prints what its `.out` file holds, also when every allocation
/// collects and when nothing is optimized. With one argument it prints what
/// its `.1.out` file holds, if there is one.
void main() {
  setUpAll(setUpFixtures);
  // Windows has no `snprintf` that a program finds by its name.
  const ofPosix = {'foreign.dart'};
  const directories = [
    'collection',
    'lists',
    'objects',
    'suspension',
    'values',
  ];
  final programs = [
    for (final directory in directories)
      for (final file in Directory('test/$directory').listSync())
        if (file.path.endsWith('.dart')) file.absolute.path,
  ]..sort();
  for (final path in programs) {
    final segments = Uri.file(path).pathSegments;
    final name = segments.last;
    final output = path.replaceFirst(RegExp(r'\.dart$'), '');
    test('${segments[segments.length - 2]}/$name', () async {
      final alone = File('$output.out').readAsStringSync();
      final more = File('$output.1.out');
      Future<void> check(String program) async {
        for (final (arguments, expected) in [
          (<String>[], alone),
          if (more.existsSync()) (['x'], more.readAsStringSync()),
        ]) {
          expect(await runTestProgram(program, arguments: arguments), (
            exitCode: 0,
            stdout: expected,
            stderr: '',
          ));
        }
      }

      for (final options in [
        for (final simplifies in [true, false])
          CompileOptions(
            target: target,
            simplifies: simplifies,
            collectsAlways: true,
          ),
        // What the command builds when it is given no switch.
        CompileOptions(target: target),
      ]) {
        await check(await build(path, options: options));
      }
    }, testOn: ofPosix.contains(name) ? '!windows' : null);
  }
}
