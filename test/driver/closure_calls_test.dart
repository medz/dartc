@TestOn('mac-os')
@Tags(['native'])
library;

import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

const _uncertainCalls = [
  (
    '''
int descend(int n) => n < 1 ? 0 : 1 + descend(n - 1);
int guarded(int n) {
  try { return descend(n); } on int { return -1; }
}
void main(List<String> args) { print(guarded(args.length + 6)); }
''',
    'SSA cannot emit guarded',
    '6\n',
  ),
  (
    '''
int fail(int n) => throw n;
int eight(int a, int b, int c, int d, int e, int f, int g, int h) =>
    fail(a + b + c + d + e + f + g + h);
int guarded(int n) {
  try { return eight(n, 2, 3, 4, 5, 6, 7, 8); }
  on int catch (error) { return error; }
}
void main(List<String> args) { print(guarded(args.length + 1)); }
''',
    'SSA cannot emit',
    '36\n',
  ),
  (
    '''
int captured(int n) {
  late int value = n;
  return (() => value)();
}
void main(List<String> args) { print(captured(args.length + 4)); }
''',
    'SSA cannot emit captured',
    '4\n',
  ),
];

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
      for (final (source, refusal, expected) in _uncertainCalls) {
        final dir = writeSources({'main.dart': source});
        for (final mir in [false, true]) {
          final output = StringBuffer(), errors = StringBuffer();
          final executable = '${dir.path}/main';
          final args = [
            '${dir.path}/main.dart',
            '--target=macos-arm64',
            if (!mir) '--no-simplify-mir',
            '-o',
            executable,
          ];
          expect(
            await runCommand(
              [...args, '--require-ssa'],
              output: output,
              errors: errors,
              sdk: packagedSdkFor,
            ),
            1,
          );
          expect('$errors', contains(refusal));
          expect(File(executable).existsSync(), isFalse);
          errors.clear();
          expect(
            await runCommand(
              [...args, '--experimental-ssa'],
              output: output,
              errors: errors,
              sdk: packagedSdkFor,
            ),
            0,
            reason: '$errors',
          );
          expect(await host.run(executable), (
            code: 0,
            output: expected,
            errors: '',
          ));
          File(executable).deleteSync();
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
