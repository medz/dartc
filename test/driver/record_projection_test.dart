@TestOn('mac-os')
@Tags(['native', 'smoke'])
library;

import 'dart:io';

import 'package:test/test.dart';

import '../support/hosts.dart';

const _arguments = [
  '19',
  '23',
  '-9',
  '4',
  '0',
  '0',
  '9223372036854775807',
  '1',
  '-9223372036854775808',
  '-1',
];
const _sums = '42\n-5\n0\n-9223372036854775808\n9223372036854775807\n';

const _artifacts = 'build/test/record_projection';

void main() {
  for (final host in Host.all.where((host) => host.target == .macosArm64)) {
    test('C calls direct and locally projected record sums', () async {
      final header = File('$_artifacts/mir-false/direct/sum.h')
          .readAsStringSync();
      for (final optimized in [false, true]) {
        final mode = '$_artifacts/mir-$optimized';
        final direct = File('$mode/direct/sum.o').readAsBytesSync();
        expect(direct, hasLength(344), reason: mode);
        expect(
          File('$mode/local/sum.o').readAsBytesSync(),
          direct,
          reason: mode,
        );
        final imports = await Process.run('/usr/bin/nm', [
          '-u',
          '$mode/local/sum.o',
        ]);
        expect(
          (imports.exitCode, imports.stdout, imports.stderr),
          (0, '', ''),
          reason: mode,
        );
        for (final name in ['direct', 'local']) {
          final work = '$mode/$name';
          expect(File('$work/sum.h').readAsStringSync(), header, reason: work);
          expect(await host.run('$work/caller', arguments: _arguments), (
            code: 0,
            output: _sums,
            errors: '',
          ), reason: work);
        }
      }
    });

    test('a C caller projects a record from a part and passes it to Dart callbacks', () async {
      for (final optimized in [false, true]) {
        final mode = '$_artifacts/mir-$optimized';
        final one = '$mode/calls-1', two = '$mode/calls-2';
        final object = File('$one/calls.o').readAsBytesSync();
        expect(object, hasLength(optimized ? 1152 : 1256), reason: mode);
        expect(File('$two/calls.o').readAsBytesSync(), object, reason: mode);
        expect(
          File('$two/calls.h').readAsStringSync(),
          File('$one/calls.h').readAsStringSync(),
          reason: mode,
        );
        expect(await host.run('$one/caller', arguments: _arguments), (
          code: 0,
          output:
              '19 42\n-9 -5\n0 0\n9223372036854775807 9223372036854775806\n'
              '-9223372036854775808 9223372036854775807\n',
          errors: '',
        ), reason: mode);
      }
    });

    test(
      'record fields run in order and escaping records retain their shape',
      () async {
        final line =
            File('test/driver/record_projection/throwing.dart')
                .readAsLinesSync()
                .indexWhere((text) => text.contains('throw StateError')) +
            1;
        final frame = RegExp(
          r'^#0\s+g\s+\(.*throwing\.dart:'
          '$line'
          r'(?::\d+)?\)',
          multiLine: true,
        );
        for (final optimized in [false, true]) {
          final mode = '$_artifacts/mir-$optimized';
          expect(await host.run('$mode/effects'), (
            code: 0,
            output:
                'f\ng\n7\nf\ng\n9\nf\ng\n9\nf\n71\ng\n92\nf\n7\n7\n13\n13\n',
            errors: '',
          ), reason: mode);
          final thrown = await host.run('$mode/throwing');
          expect(thrown.code, isPositive, reason: mode);
          expect(thrown.output, 'f\ng\n', reason: mode);
          expect(
            thrown.errors,
            startsWith(
              'Unhandled exception:\nBad state: record field failed\n',
            ),
            reason: mode,
          );
          expect(thrown.errors, matches(frame), reason: mode);
          expect(
            await host.run('$mode/escape', arguments: ['one', 'two', 'three']),
            (code: 0, output: '3:-1\nother shape\n', errors: ''),
            reason: mode,
          );
        }
      },
    );
  }
}
