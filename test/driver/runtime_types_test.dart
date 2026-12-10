@TestOn('mac-os')
@Tags(['native', 'smoke'])
library;

import 'dart:io';

import 'package:test/test.dart';

import '../support/hosts.dart';

void main() {
  for (final host in Host.all.where((h) => h.target == .macosArm64)) {
    for (final mir in [false, true]) {
      test(
        'SSA type checks preserve cast values and failures, MIR=$mir',
        () async {
          final path = 'build/test/runtime_types/mir-$mir';
          final args = ['alternate'];
          final oracle = await Process.run(Platform.resolvedExecutable, [
            'test/programs/generics/runtime_type_arguments_survive_calls.dart',
            ...args,
          ]);
          expect(oracle.exitCode, 0, reason: '${oracle.stderr}');
          expect(await host.run('$path/program', arguments: args), (
            code: 0,
            output: oracle.stdout,
            errors: '',
          ));
          expect(File('$path/exercise.o').lengthSync(), mir ? 360 : 400);
          expect(await host.run('$path/caller'), (
            code: 0,
            output: 'ok\n',
            errors: '',
          ));
        },
      );
    }
  }
}
