@Tags(['native', 'shared'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// Each program prints what its `.out` file holds, also when every allocation
/// collects and when nothing is optimized, and those for collections when
/// objects move. With one argument it prints what its `.1.out` file holds, if
/// there is one.
void main() {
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
    final name = segments.last, group = segments[segments.length - 2];
    final output = path.replaceFirst(RegExp(r'\.dart$'), '');
    test('$group/$name', () async {
      final alone = File('$output.out').readAsStringSync();
      final more = File('$output.1.out');
      Future<void> check(String program) async {
        for (final (arguments, expected) in [
          (<String>[], alone),
          if (more.existsSync()) (['x'], more.readAsStringSync()),
        ]) {
          await expectResult(program, (
            exitCode: 0,
            stdout: expected,
            stderr: '',
          ), arguments: arguments);
        }
      }

      await [
        for (final options in [
          for (final optimize in [true, false])
            CompileOptions(
              target: target,
              optimize: optimize,
              collectsAlways: true,
            ),
          // What the command builds when it is given no switch.
          CompileOptions(target: target),
          // A small program moves its objects only if it is given threads.
          if (group == 'collection') CompileOptions(target: target, threads: 2),
        ])
          build(path, options: options).then(check),
      ].wait;
    }, testOn: ofPosix.contains(name) ? '!windows' : null);
  }

  for (final name in ['young', 'weak']) {
    final path = 'test/moves/$name';
    test('$path.dart keeps what lives on when it moves', () async {
      for (final threads in [null, 2]) {
        await expectResult(
          await build(
            '$path.dart',
            options: CompileOptions(target: target, threads: threads),
          ),
          (
            exitCode: 0,
            stdout: File('$path.out').readAsStringSync(),
            stderr: '',
          ),
        );
      }
    });
  }
}
