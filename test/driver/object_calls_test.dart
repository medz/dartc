@TestOn('mac-os')
@Tags(['native', 'smoke'])
library;

import 'dart:io';

import 'package:test/test.dart';

import '../support/hosts.dart';

void main() {
  for (final host in Host.all.where((h) => h.target == .macosArm64)) {
    test(
      'SSA preserves object identity, virtual calls and missing invocations',
      () async {
        final source = File(
          'test/programs/classes/objects_keep_identity_across_calls.dart',
        );
        for (final args in [
          <String>[],
          ['alternate'],
        ]) {
          final oracle = await Process.run(Platform.resolvedExecutable, [
            source.path,
            ...args,
          ]);
          expect(oracle.exitCode, 0, reason: '${oracle.stderr}');
          for (final mir in [false, true]) {
            final path = 'build/test/object_calls/mir-$mir/full';
            expect(await host.run(path, arguments: args), (
              code: 0,
              output: oracle.stdout,
              errors: '',
            ), reason: path);
          }
        }
        for (final mir in [false, true]) {
          final path = 'build/test/object_calls/mir-$mir/overrides';
          expect(await host.run(path), (
            code: 0,
            output: '4\n40\n6\n60\n',
            errors: '',
          ), reason: path);
        }
      },
    );

    test('C calls known and runtime-selected Dart receivers', () async {
      for (final mir in [false, true]) {
        for (final (name, bytes, expected) in [
          ('known', mir ? 448 : 512, '24 24\n'),
          ('variable', mir ? 560 : 656, '14 24\n'),
        ]) {
          final path = 'build/test/object_calls/mir-$mir/$name';
          expect(File('$path/exercise.o').lengthSync(), bytes, reason: path);
          expect(await host.run('$path/caller'), (
            code: 0,
            output: expected,
            errors: '',
          ), reason: path);
        }
      }
    });
  }
}
