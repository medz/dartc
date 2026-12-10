@TestOn('mac-os')
@Tags(['native', 'smoke'])
library;

import 'dart:io';

import 'package:test/test.dart';

import '../support/closure_cases.dart';
import '../support/hosts.dart';

void main() {
  for (final host in Host.all.where((h) => h.target == .macosArm64)) {
    test(
      'closures retain captures, bind arguments and propagate exceptions',
      () async {
        for (final (name, program, args) in [
          ('full', 'closures_keep_their_context', <String>[]),
          ('full', 'closures_keep_their_context', ['alternate']),
          ('shared', 'closures_share_captured_parameters', <String>[]),
          ('completing', 'closures_respect_completing_paths', <String>[]),
          ('completing', 'closures_respect_completing_paths', ['alternate']),
        ]) {
          final source = File('test/programs/closures/$program.dart');
          final oracle = await Process.run(Platform.resolvedExecutable, [
            source.path,
            ...args,
          ]);
          expect(oracle.exitCode, 0, reason: '${oracle.stderr}');
          for (final mir in [false, true]) {
            final path = 'build/test/closure_calls/mir-$mir/$name';
            expect(await host.run(path, arguments: args), (
              code: 0,
              output: oracle.stdout,
              errors: '',
            ), reason: path);
          }
        }
      },
    );

    test('closure calls keep checked fallback for unproven bodies', () async {
      for (final name in closureFallbacks.keys) {
        final oracle = await Process.run(Platform.resolvedExecutable, [
          'test/driver/closure_calls/fallback/$name.dart',
        ]);
        expect(oracle.exitCode, 0, reason: '$name: ${oracle.stderr}');
        expect(oracle.stderr, isEmpty, reason: name);
        for (final mir in [false, true]) {
          final executable = 'build/test/closure_calls/mir-$mir/fallback/$name';
          expect(await host.run(executable), (
            code: 0,
            output: oracle.stdout,
            errors: '',
          ), reason: executable);
        }
      }
    });

    test(
      'C calls immediate, escaping and runtime-selected functions',
      () async {
        for (final mir in [false, true]) {
          for (final (name, bytes, expected) in [
            ('immediate', mir ? 360 : 408, '5 10\n'),
            ('escaping', 432, '5 10\n'),
            ('selected', mir ? 552 : 624, '11 13\n'),
          ]) {
            final path = 'build/test/closure_calls/mir-$mir/$name';
            expect(File('$path/exercise.o').lengthSync(), bytes, reason: path);
            expect(await host.run('$path/caller'), (
              code: 0,
              output: expected,
              errors: '',
            ), reason: path);
          }
        }
      },
    );
  }
}
