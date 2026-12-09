import 'dart:io';

import 'package:dartc/compiler_api.dart' show Optimization;
import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

void main() {
  for (final optimize in [false, true]) {
    test(
      'shared initializer effects use incoming values, MIR=$optimize',
      () async {
        final work = writePackageSources({
          'api.dart': '''
import 'dart:ffi';
import 'package:dartc/interop.dart';
int a = 0;
int b = 0;
int visits = 0;
int written = 2;
int value = again();
void swap() { final old = a; a = b; b = old; }
void twice() { swap(); swap(); }
int again() {
  a = visits++;
  b = 0;
  twice();
  written = 35;
  return a < 1 ? value : 7;
}
@Export<Int64 Function()>()
int sample() => value + visits;
@Export<Int64 Function()>()
int readWritten() => written;
''',
          'caller.c': '''
#include "api.h"
int main(void) { return sample() != 9 || sample() != 9 || readWritten() != 35; }
''',
        });
        await _object(
          work,
          {'sample', 'readWritten', 'get:value', 'swap'},
          optimize,
          optimize ? 1472 : 1648,
        );
      },
    );
    test(
      'a final initializer can skip its recursive edge, MIR=$optimize',
      () async {
        final work = writePackageSources({
          'api.dart': '''
import 'dart:ffi';
import 'package:dartc/interop.dart';
int visits = 0;
final int value = init();
int init() => visits++ < 1 ? 7 : value;
@Export<Int64 Function()>()
int read() => value;
''',
          'caller.c': '''
#include "api.h"
int main(void) { return read() != 7 || read() != 7; }
''',
        });
        await _object(
          work,
          {'read', 'get:value', 'init'},
          optimize,
          optimize ? 968 : 1024,
        );
      },
    );
    test(
      'record projections in an initializer use the caller’s arguments, MIR=$optimize',
      () async {
        final work = writePackageSources({
          'api.dart': r'''
import 'dart:ffi';
import 'package:dartc/interop.dart';
final int value = init();
(int, int) reverse(int x, int y) => (y, x);
int left((int, int) p) => p.$1;
int pick(int a, int b) => left(reverse(b, a));
int init() => pick(0, 1) < 1 ? 7 : value;
@Export<Int64 Function()>()
int read() => value;
''',
          'caller.c': '''
#include "api.h"
int main(void) { return read() != 7; }
''',
        });
        await _object(
          work,
          {'read', 'get:value', 'init'},
          optimize,
          optimize ? 944 : 1016,
        );
      },
    );
    test(
      'assigned bindings on feasible paths skip the throwing initializer, MIR=$optimize',
      () async {
        final work = writePackageSources({
          'api.dart': '''
import 'dart:ffi';
import 'package:dartc/interop.dart';
int value = fail();
int fail() => throw 42;
int change(int n) => value = n + 1;
void store(int n) { change(n); }
int loadValue() => value;
@Export<Int64 Function(Int64)>()
int replace(int n) {
  if (n < 0) {
    final floor = n < -1 ? 1 : 1;
    if (floor + 2 < 2 + 2) store(n);
    return loadValue();
  }
  if (n < 3) { value = 7; } else { value = n + 2; }
  return loadValue();
}
''',
          'caller.c': '''
#include "api.h"
int main(void) { return replace(-1) == 0 && replace(1) == 7 && replace(40) == 42 ? 0 : 1; }
''',
        });
        await _object(work, {'replace', 'set:value'}, optimize, 1056);
      },
    );
    test(
      'local declarators run in order, but library initializers are lazy, MIR=$optimize',
      () async {
        final work = writePackageSources({
          'api.dart': """
import 'dart:ffi';
import 'package:dartc/interop.dart';
int value = fail();
int fail() => throw 42;
int number = 42;
int first = (number = 7) + 1, second = number;
@Export<Int64 Function()>()
int read() { int a = (value = 7) + 1, b = value; return a + b + second; }
""",
          'caller.c': """
#include "api.h"
int main(void) { return read() != 57; }
""",
        });
        await _object(
          work,
          {'read', 'set:value', 'get:second'},
          optimize,
          1152,
        );
      },
    );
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
          optimize ? 1776 : 1824,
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
          optimize ? 3064 : 3104,
        );
      },
    );
    test(
      'acyclic helpers summarize distinct inputs and binding writes, MIR=$optimize',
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
int f0(int n) { if (n < 0) return 0; return 0; }
${[for (var n = 1; n <= 30; n++) 'int f$n(int x) => f${n - 1}(x + x) + f${n - 1}(x + x + 1);'].join('\n')}
int again() {
  flag = f30(0);
  if (flag < 0) return value;
  put(); flag = 0; put();
  if (flag < 1) return value;
  return visits++ < 1 ? value : 7;
}
@Export<Int64 Function()>()
int read() => value;
""",
        });
        // Compile the diamond, rather than executing its two billion native calls.
        await _object(
          work,
          {'read', 'get:value', if (!optimize) 'set:flag', 'f30'},
          optimize,
          optimize ? 3344 : 3400,
        );
      },
    );
    test('deep recursion and long helper chains are refused, MIR=$optimize', () async {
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
            'final int value = again();\nint visits = 0;\n'
                'int again() => visits++ < 1 ? value : 7;\nint read(int n) => value;',
            'reentrant initialization of final variable',
          ),
          (
            'int value = again() + 1;\nint again() => value + 1;\nint read(int n) => value;',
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
            'int value = fail();\nint fail() => throw 42;\n'
                'int marked = (value = 7) + 1;\n'
                'int read(int n) { marked = 9; return marked + value; }',
            'initializer of value',
          ),
          (
            'int value = fail();\nint fail() => throw 42;\nvoid maybe(int n) { if (n < 0) return; value = n; }\n'
                'int read(int n) { maybe(n); return value; }',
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
          final column = source.startsWith('final ') ? 19 : 13;
          expect(
            '$errors',
            contains('$path:1:$column: Not supported yet: $reason'),
          );
        }
      },
    );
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
  int pureBytes,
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
      requiredBodies: {
        for (final name in bodies) (library: file.uri.toString(), name: name),
      },
    ),
  );
  expect(made.bytes.length, pureBytes);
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
