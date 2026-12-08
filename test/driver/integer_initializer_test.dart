import 'dart:io';

import 'package:dartc/compiler_api.dart' show Optimization;
import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

void main() {
  for (final optimize in [false, true]) {
    test(
      'assigned bindings skip the throwing initializer, MIR=$optimize',
      () async {
        final work = writePackageSources({
          'api.dart': '''
import 'dart:ffi';
import 'package:dartc/interop.dart';
int value = fail();
int fail() => throw 42;
int change(int n) => value = n + 1;
@Export<Int64 Function(Int64)>()
int replace(int n) {
  if (n < 0) { value = 7; change(n); return value; }
  if (n < 3) { value = 7; } else { value = n + 2; }
  return value;
}
''',
          'caller.c': '''
#include "api.h"
int main(void) { return replace(-1) == 0 && replace(1) == 7 && replace(40) == 42 ? 0 : 1; }
''',
        });
        final file = File('${work.path}/api.dart');
        final made = await compileLibrary(
          file.path,
          .object,
          name: 'api.o',
          options: CompileOptions(
            target: .macosArm64,
            experimentalSsa: true,
            optimizations: optimize ? {...Optimization.values} : {},
          ),
          ssaContract: SsaObjectContract(
            requiredBodies: {
              for (final name in ['replace', 'set:value'])
                (library: file.uri.toString(), name: name),
            },
          ),
        );
        if (Host.local case final host?) {
          File('${work.path}/api.o').writeAsBytesSync(made.bytes);
          File('${work.path}/api.h').writeAsStringSync(made.header);
          final built = host.compileC([
            'caller.c',
            'api.o',
            '-o',
            'caller',
          ], work.path);
          expect(built.exitCode, 0, reason: '${built.stderr}');
          expect((await host.run('${work.path}/caller')).code, 0);
        }
      },
    );
    test('a mixed closure can assign without reading, MIR=$optimize', () async {
      final work = writeSources({
        'main.dart': '''
String text = 'hello';
int value = fail();
int fail() => throw 42;
void run(void Function() f) => f();
void main() { run(() { value = 7; }); print(text); }
''',
      });
      final path = '${work.path}/main.dart', output = '${work.path}/app';
      final errors = StringBuffer();
      final status = await runCommand(
        [
          path,
          '--target=macos-arm64',
          '--experimental-ssa',
          if (!optimize) '--no-simplify-mir',
          '-o',
          output,
        ],
        output: StringBuffer(),
        errors: errors,
        sdk: packagedSdkFor,
      );
      expect(status, 0, reason: '$errors');
      if (Host.local case final host?) {
        final run = await host.run(output);
        expect((run.code, run.output), (0, 'hello\n'));
      }
    });
    test(
      'unproved initializer paths retain their source location, MIR=$optimize',
      () async {
        for (final (source, reason) in [
          (
            'int value = again() + 1;\nint again() => value + 1;\nint read(int n) => value;',
            'unproven recursion',
          ),
          (
            'int value = again();\nint again() => value + 1;\nint call(int Function() f) => f();\n'
                'int read(int n) { try { return call(() => value); } on StackOverflowError { return n; } }',
            'unproven recursion',
          ),
          (
            'int value = again();\nint visits = 0;\nint again() => visits++ < 1 ? value : 7;\nint read(int n) { visits = n; return value; }',
            'unproven recursion',
          ),
          (
            'int value = fail();\nint fail() => throw 42;\nint read(int n) { if (n < 1) value = 4; return value; }',
            'initializer of value',
          ),
        ]) {
          final work = writeSources({
            'main.dart': '$source\nvoid main() => print(read(0));',
          });
          final path = '${work.path}/main.dart', errors = StringBuffer();
          final status = await runCommand(
            [
              path,
              '--target=macos-arm64',
              '--experimental-ssa',
              if (!optimize) '--no-simplify-mir',
              '-o',
              '${work.path}/app',
            ],
            output: StringBuffer(),
            errors: errors,
            sdk: packagedSdkFor,
          );
          expect(status, 1, reason: source);
          expect('$errors', contains('$path:1:13: Not supported yet: $reason'));
        }
      },
    );
    for (final kind in ['exe', 'object', 'static']) {
      for (final (used, ssa) in [(true, true), (false, true), (true, false)]) {
        test(
          '$kind closure access to a throwing initializer, used=$used, SSA=$ssa, MIR=$optimize',
          () async {
            final expression = used ? 'read(() => value)' : '42';
            final imports = kind != 'exe'
                ? "import 'dart:ffi';\nimport 'package:dartc/interop.dart';\n"
                : '';
            final entry = kind != 'exe'
                ? '@Export<Int64 Function()>()\nint inspect() => $expression;'
                : 'void main() => print($expression);';
            final work = writePackageSources({
              'app.dart':
                  '''${imports}int value = initialize();
int initialize() => throw StateError('unbound');
int read(int Function() f) => f();
$entry
''',
            });
            final path = '${work.path}/app.dart', errors = StringBuffer();
            final status = await runCommand(
              [
                path,
                '--target=macos-arm64',
                if (ssa) '--experimental-ssa',
                if (kind != 'exe') '--kind=$kind',
                if (!optimize) '--no-simplify-mir',
                '-o',
                '${work.path}/program',
              ],
              output: StringBuffer(),
              errors: errors,
              sdk: packagedSdkFor,
            );
            expect(status, used && ssa ? 1 : 0, reason: '$errors');
            if (used && ssa) {
              final line = kind != 'exe' ? 3 : 1;
              expect(
                '$errors',
                contains(
                  '$path:$line:13: Not supported yet: initializer of value',
                ),
              );
            }
          },
        );
      }
    }
  }
}
