@TestOn('mac-os')
@Tags(['native'])
library;

import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

void main() {
  for (final host in Host.all.where((host) => host.target == .macosArm64)) {
    for (final optimize in [false, true]) {
      final flags = [
        '--target=macos-arm64',
        '--experimental-ssa',
        if (!optimize) '--no-simplify-mir',
      ];
      test(
        'spawned isolates have independent integer bindings, MIR $optimize',
        () async {
          final output = '${writeSources({}).path}/program';
          final errors = StringBuffer();
          final status = await runCommand(
            [
              'test/driver/isolate_bindings.dart',
              ...flags,
              '--symbols',
              '-o',
              output,
            ],
            output: StringBuffer(),
            errors: errors,
            sdk: packagedSdkFor,
          );
          expect(status, 0, reason: '$errors');
          final run = await host.run(output);
          expect(
            (run.code, run.output),
            (0, '23\n[25, 22, 1]\n[18, 15, 1]\n[99, 1]\n'),
          );
          final names = Process.runSync('nm', ['-j', output]).stdout as String;
          for (final name in [
            'change',
            'initialize',
            'get:balance',
            'set:balance',
          ]) {
            expect(
              names,
              matches(
                RegExp(
                  '^ssa\\.\\d+\\.${RegExp.escape(name)}\$',
                  multiLine: true,
                ),
              ),
            );
          }
        },
      );

      test(
        'refuses an integer initializer that may throw, MIR $optimize',
        () async {
          final work = writeSources({
            'library.dart': '''
int value = initialize();
int initialize() => throw StateError('unbound');

void main() => print(value);
''',
          });
          final path = '${work.path}/library.dart', errors = StringBuffer();
          final status = await runCommand(
            [path, ...flags, '-o', '${work.path}/program'],
            output: StringBuffer(),
            errors: errors,
            sdk: packagedSdkFor,
          );
          expect(status, 1);
          expect(
            '$errors',
            contains('$path:1:13: Not supported yet: initializer of value'),
          );
        },
      );
    }
  }
}
