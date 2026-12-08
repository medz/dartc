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
int store(int n) => change(n);
@Export<Int64 Function(Int64)>()
int replace(int n) {
  if (n < 0) { store(n); return value; }
  if (n < 3) { value = 7; } else { value = n + 2; }
  return value;
}
''',
          'caller.c': '''
#include "api.h"
int main(void) { return replace(-1) == 0 && replace(1) == 7 && replace(40) == 42 ? 0 : 1; }
''',
        });
        await _object(work, {'replace', 'set:value'}, optimize, 1008);
      },
    );
    test(
      'earlier non-late declarators bind later reads, MIR=$optimize',
      () async {
        final work = writePackageSources({
          'api.dart': """
import 'dart:ffi';
import 'package:dartc/interop.dart';
int value = fail();
int fail() => throw 42;
@Export<Int64 Function()>()
int read() { int a = (value = 7) + 1, b = value; return a + b; }
""",
          'caller.c': """
#include "api.h"
int main(void) { return read() != 15; }
""",
        });
        await _object(work, {'read', 'set:value'}, optimize, 856);
      },
    );
    test('mixed closures read only after assignment, MIR=$optimize', () async {
      final work = writeSources({
        'main.dart': '''
String text = 'hello';
int value = fail();
int fail() => throw 42;
void run(void Function() f) => f();
void store(int n) { value = n; }
void main() {
  run(() { int a = (value = 7) + 1, b = value; print(a + b); });
  run(() { store(42); print(value); });
  run(() { value = 7; print(value); });
  run(() { value = 3; });
  print(text);
}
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
        expect((run.code, run.output), (0, '15\n42\n7\nhello\n'));
      }
    });
    test('a mixed export calls the bound reader, MIR=$optimize', () async {
      final work = writePackageSources({
        'api.dart': """
import 'dart:ffi';
import 'package:dartc/interop.dart';
int value = fail();
int fail() => throw 42;
int run(int Function() f) => f();
@Export<Int64 Function(Int64)>()
int sample(int n) => run(() { value = n; return value; });
""",
        'caller.c': """
#include "api.h"
int main(void) { return !(sample(42) == 42 && sample(-7) == -7); }
""",
      });
      await _object(work, {'bound:value', 'set:value'}, optimize, null);
    });
    test(
      'signed counters bound reentry without enumerating literals, MIR=$optimize',
      () async {
        final work = writePackageSources({
          'api.dart': """
import 'dart:ffi';
import 'package:dartc/interop.dart';
int visits = 0;
int value = again();
int again() => visits++ < 3 + 4 ? value + 1 : 35;
int count = 0;
int other = down();
int down() => -6 < count-- ? other + 1 : 36;
int edge = 9223372036854775804;
int last = nearMax();
int nearMax() => edge++ < 9223372036854775807 ? last + 1 : edge;
@Export<Int64 Function(Int64)>()
int sample(int n) {
  if (n < 1) return value;
  if (n < 2) return visits;
  if (n < 3) return other;
  if (n < 4) return count;
  return last;
}
""",
          'caller.c': """
#include "api.h"
int main(void) {
  return !(sample(0) == 42 && sample(1) == 8 && sample(2) == 42 &&
           sample(3) == -7 && sample(4) == INT64_MIN + 3);
}
""",
        });
        await _object(
          work,
          {'sample', 'get:value', 'get:other', 'get:last'},
          optimize,
          1824,
        );
      },
    );
    test(
      'short reentry fits the minimum pthread stack, MIR=$optimize',
      () async {
        final work = writePackageSources({
          'api.dart':
              """
import 'dart:ffi';
import 'package:dartc/interop.dart';
int value = again();
${_partitioned(3)}
@Export<Int64 Function()>()
int read() => value;
""",
          'caller.c': """
#include <limits.h>
#include <pthread.h>
#include "api.h"
static void *run(void *out) { *(int64_t *)out = read(); return 0; }
int main(void) {
  pthread_attr_t attr; pthread_t t; int64_t result = 0;
  if (pthread_attr_init(&attr) || pthread_attr_setstacksize(&attr, PTHREAD_STACK_MIN) ||
      pthread_create(&t, &attr, run, &result)) return 1;
  pthread_attr_destroy(&attr);
  return pthread_join(t, 0) || result != 10;
}
""",
        });
        await _object(
          work,
          {'read', 'get:value', 'again', 'f29'},
          optimize,
          3104,
        );
      },
    );
    test(
      'repeated initializer calls replay their writes, MIR=$optimize',
      () async {
        final work = writePackageSources({
          'api.dart':
              """
import 'dart:ffi';
import 'package:dartc/interop.dart';
int value = again();
int visits = 0;
int flag = 0;
int put() => flag = 1;
int f0() => 0;
${[for (var n = 1; n <= 30; n++) 'int f$n() => f${n - 1}() + f${n - 1}();'].join('\n')}
int again() {
  f30(); put(); flag = 0; put();
  if (flag < 1) return value;
  return visits++ < 1 ? value : 7;
}
@Export<Int64 Function()>()
int read() => value;
""",
        });
        // Compile the diamond, rather than executing its two billion native calls.
        await _object(work, {'read', 'get:value', 'set:flag'}, optimize, 2624);
      },
    );
    test('large and cached stack peaks refuse a C export, MIR=$optimize', () async {
      for (final source in [
        'int value = again();\nint visits = 0;\nint again() => visits++ < 1000000000 ? value + 1 : 7;\n'
            'int read(int n) => value;',
        'int value = again();\n${_partitioned(1 << 30)}\nint read(int n) => value;',
        'int value = again();\nint visits = 0;\n'
            'int again() { f55(); return visits < 0 ? value : g55(); }\n'
            'int f0() => 7;\nint g0() => f55();\n'
            '${[
              for (final name in ['f', 'g'])
                for (var i = 1; i <= 55; i++) 'int $name$i() => $name${i - 1}() + 1;',
            ].join('\n')}\n'
            'int read(int n) => value;',
      ]) {
        final work = writePackageSources({
          'api.dart':
              """
import 'dart:ffi';
import 'package:dartc/interop.dart';
$source
@Export<Int64 Function()>()
int sample() => read(0);
""",
        });
        final path = '${work.path}/api.dart', errors = StringBuffer();
        final status = await runCommand(
          [
            path,
            '--target=macos-arm64',
            '--experimental-ssa',
            '--kind=object',
            if (!optimize) '--no-simplify-mir',
            '-o',
            '${work.path}/api.o',
          ],
          output: StringBuffer(),
          errors: errors,
          sdk: packagedSdkFor,
        );
        expect(status, 1, reason: source);
        expect(
          '$errors',
          contains(
            '$path:3:13: Not supported yet: unproven recursion '
            'in initializer of value within 4096 bytes of native stack.',
          ),
          reason: source,
        );
      }
    });
    test(
      'unproved initializer paths retain their source location, MIR=$optimize',
      () async {
        for (final (source, reason) in [
          (
            'int value = fail();\nint fail() => throw 42;\n'
                'int read(int n) { int a = value, b = (value = 7) + 1; return a + b; }',
            'initializer of value',
          ),
          (
            'int value = fail();\nint fail() => throw 42;\n'
                'int read(int n) { late int a = (value = 7) + 1, b = value; return b + a; }',
            'initializer of value',
          ),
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
          (
            'int value = fail();\nint fail() => throw 42;\nvoid maybe(int n) { if (n < 0) return; value = n; }\n'
                'int read(int n) { maybe(n); return value; }',
            'initializer of value',
          ),
          (
            'int value = fail();\nint fail() => throw 42;\nint store() => value = 7;\n'
                'int read(int n) { late int deferred = store(); return value + deferred; }',
            'initializer of value',
          ),
          (
            'int value = again();\nint visits = 0;\nint again() { visits++; return value; }\nint read(int n) => value;',
            'unproven recursion',
          ),
          (
            'int value = again();\nint flag = 0;\nint put() => flag = 1;\n'
                'int again() { put(); flag = 0; put(); return flag < 1 ? 7 : value; }\nint read(int n) => value;',
            'unproven recursion',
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

/// Sign tests that split the counter range into one-value intervals, even
/// though each iteration calls only one helper per level.
String _partitioned(int limit) =>
    """
int visits = 0;
int again() { final n = visits++; f29(n - 536870912); return n < $limit ? value + 1 : 7; }
int f0(int n) { if (n < 0) return 0; return 0; }
${[for (var i = 1; i < 30; i++) 'int f$i(int n) => n < 0 ? f${i - 1}(n + ${1 << (i - 1)}) : f${i - 1}(n - ${1 << (i - 1)});'].join('\n')}
""";

/// Without a C caller the contract stops at the complete object.
Future<void> _object(
  Directory work,
  Set<String> bodies,
  bool optimize,
  int? pureBytes,
) async {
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
      allowsLegacy: pureBytes == null,
      requiredBodies: {
        for (final name in bodies) (library: file.uri.toString(), name: name),
      },
    ),
  );
  if (pureBytes != null) expect(made.bytes.length, pureBytes);
  if (!File('${work.path}/caller.c').existsSync()) return;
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
}
