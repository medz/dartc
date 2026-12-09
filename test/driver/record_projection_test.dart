@TestOn('mac-os')
@Tags(['native'])
library;

import 'dart:io';

import 'package:dartc/compiler_api.dart' show Optimization;
import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

const _fixture = 'test/driver/record_projection';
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

String _uri(String path) =>
    Uri.file(File(path).resolveSymbolicLinksSync()).toString();

void main() {
  for (final host in Host.all.where((host) => host.target == .macosArm64)) {
    test('C calls direct and locally projected record sums', () async {
      final work = writeSources({});
      final header = File('${work.path}/sum.h');
      void cc(List<String> args) {
        final result = host.compileC(args, work.path);
        expect(result.exitCode, 0, reason: '${result.stderr}');
      }

      for (final optimized in [false, true]) {
        List<int>? direct;
        for (final fixture in ['direct', 'local']) {
          final source = '$_fixture/$fixture.dart';
          final object = await compileLibrary(
            source,
            .object,
            name: '${work.path}/sum.o',
            options: CompileOptions(
              target: host.target,
              experimentalSsa: true,
              optimizations: optimized ? {...Optimization.values} : {},
            ),
            ssaContract: SsaObjectContract(
              requiredBodies: {(library: _uri(source), name: 'sum')},
            ),
          );
          if (!header.existsSync()) {
            header.writeAsStringSync(object.header);
            cc([
              '-Wall',
              '-Werror',
              '-I.',
              '-c',
              File('$_fixture/caller.c').absolute.path,
              '-o',
              'caller.o',
            ]);
          }
          expect(object.header, header.readAsStringSync());
          direct ??= object.bytes;
          if (optimized && fixture == 'local') {
            expect(
              object.bytes,
              direct,
              reason: 'the local record costs only its fields',
            );
          }
          final path = '${work.path}/sum.o';
          File(path).writeAsBytesSync(object.bytes);
          if (fixture == 'local') {
            final imports = await Process.run('/usr/bin/nm', ['-u', path]);
            expect(
              (imports.exitCode, imports.stdout, imports.stderr),
              (0, '', ''),
            );
          }
          cc(['caller.o', 'sum.o', '-o', 'caller']);
          expect(await host.run('${work.path}/caller', arguments: _arguments), (
            code: 0,
            output: _sums,
            errors: '',
          ), reason: '$fixture, MIR optimization $optimized');
        }
      }
    });

    test(
      'record fields run in order and escaping records retain their shape',
      () async {
        final work = writeSources({});
        for (final optimized in [false, true]) {
          for (final fixture in ['effects', 'throwing', 'escape']) {
            final source = '$_fixture/$fixture.dart';
            final output = '${work.path}/$fixture';
            final pure = fixture == 'effects';
            final report = StringBuffer(), errors = StringBuffer();
            final code = await runCommand(
              [
                source,
                '--target=macos-arm64',
                if (pure) '--require-ssa' else '--experimental-ssa',
                '--report-backend',
                if (!optimized) '--no-simplify-mir',
                if (pure) '--symbols',
                '-o',
                output,
              ],
              output: report,
              errors: errors,
              sdk: packagedSdkFor,
              executableContract: pure
                  ? SsaExecutableContract(
                      requiredBodies: {(library: _uri(source), name: 'main')},
                    )
                  : null,
            );
            final reason = '$fixture, MIR optimization $optimized';
            expect(code, 0, reason: '$reason\n$errors');
            final run = await host.run(
              output,
              arguments: ['one', 'two', 'three'],
            );
            if (pure) {
              expect('$report', 'backend=ssa target=macos-arm64\n');
              expect(run, (
                code: 0,
                output: 'f\ng\n7\nf\ng\n9\n',
                errors: '',
              ), reason: reason);
              final names = await Process.run('/usr/bin/nm', ['-j', output]);
              expect(names.exitCode, 0, reason: '${names.stderr}');
              expect(
                names.stdout,
                matches(RegExp(r'^ssa\.\d+\.g$', multiLine: true)),
              );
            } else {
              expect(
                '$report',
                startsWith('backend=legacy target=macos-arm64\n'),
              );
              if (fixture == 'throwing') {
                expect(run.code, isPositive, reason: reason);
                expect(run.output, 'f\ng\n');
                expect(
                  run.errors,
                  startsWith(
                    'Unhandled exception:\nBad state: record field failed\n',
                  ),
                );
                final line =
                    File(source).readAsLinesSync().indexWhere(
                      (text) => text.contains('throw StateError'),
                    ) +
                    1;
                expect(
                  run.errors,
                  matches(
                    RegExp(
                      r'^#0\s+g\s+\(.*throwing\.dart:'
                      '$line'
                      r'(?::\d+)?\)',
                      multiLine: true,
                    ),
                  ),
                );
              } else {
                expect(run, (
                  code: 0,
                  output: '3:-1\nother shape\n',
                  errors: '',
                ), reason: reason);
              }
            }
          }
        }
      },
    );
  }
}
