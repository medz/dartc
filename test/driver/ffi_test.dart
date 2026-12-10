@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(8)
library;

import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/hosts.dart';
import '../support/compiler.dart';
import 'ffi_addresses.dart';
import 'ffi_handles.dart';
import 'ffi_ports.dart';
import 'ffi_programs.dart';
import 'ffi_variables.dart';
import 'finalizers.dart';
import 'random_native.dart';

/// Checks that the program [source] does what it does officially.
///
/// It may create too much to collect always. Where the official runtime is
/// wrong, what it prints is replaced as [deviations] has it.
Future<void> _agrees(
  String source,
  String c, {
  bool isLong = false,
  bool comparesErrors = false,
  bool comparesFirstError = false,
  Map<String, String> deviations = const {},
  Duration? nativeLimit,
}) async {
  final directory = writeSources({});
  final library = '${directory.path}/library.so';
  final path = '${directory.path}/main.dart';
  File(path).writeAsStringSync(source.replaceAll('LIBRARY', library));
  await Host.local!.buildLibrary(c, library);
  final official = await Process.run('$hostSdk/bin/dart', ['run', path]);
  if (!comparesFirstError) {
    expect(official.stdout, isNotEmpty, reason: '${official.stderr}');
  }
  var expected = official.stdout as String;
  for (final MapEntry(key: printed, value: instead) in deviations.entries) {
    expect(expected, contains(printed));
    expected = expected.replaceFirst(printed, instead);
  }
  for (final host in Host.all) {
    if (host.isLinux) await host.buildLibrary(c, library);
    for (final collectsAlways in [false, if (!isLong) true]) {
      final program = '${directory.path}/program';
      writeProgram(
        await compileProgram(
          path,
          CompileOptions(target: host.target, collectsAlways: collectsAlways),
        ),
        program,
      );
      final compiled = await host.run(program, limit: nativeLimit);
      final reason =
          '${host.target}, collecting always: $collectsAlways\n'
          '${compiled.errors}';
      expect(
        compiled.output
            .replaceAll(host.target.label, 'macos_arm64')
            // What stands for all libraries.
            .replaceAll('handle=0x0\n', 'handle=0xfffffffffffffffe\n'),
        expected,
        reason: reason,
      );
      expect(compiled.code, official.exitCode, reason: reason);
      if (comparesErrors) {
        expect(compiled.errors, official.stderr, reason: reason);
      }
      if (comparesFirstError) {
        // Officially the error is told with where in the source of the VM it
        // is, and a dump of the stack, whose addresses differ each time.
        final first = (official.stderr as String).split('\n').first;
        expect(
          compiled.errors,
          '${first.replaceFirst(RegExp(r'^\S+: \d+: error: '), '')}\n',
          reason: reason,
        );
      }
    }
  }
}

void main() {
  group('dart:ffi', () {
    test('numbers, pointers and libraries', () async {
      await _agrees(numbersDart, numbersC);
    });

    test('structs, unions and arrays', () async {
      await _agrees(structsDart, structsC);
    });

    test('variables', () async {
      await _agrees(variablesDart, variablesC);
    });

    test('addresses of parts of objects', () async {
      await _agrees(addressesDart, '');
    });

    test('names of types and functions', () async {
      await _agrees(namesDart, '');
    });

    test('finalizers', () async {
      await _agrees(finalizersDart, finalizersC, isLong: true);
    });

    test('finalizable locals in loops and across scope exits', () async {
      await _agrees(finalizableExitsDart, finalizersC);
    });

    test('weak references', () async {
      await _agrees(weakDart, '', isLong: true);
    });

    test('callbacks', () async {
      await _agrees(callbacksDart, callbacksC, isLong: true);
      final short = callbacksDart.replaceFirst('i < 3000', 'i < 3');
      await _agrees(short, callbacksC);
    });

    test('callbacks that throw', () async {
      await _agrees(throwingDart, callbacksC);
    });

    test('callbacks from other threads', () async {
      await _agrees(listeningDart, callbacksC);
    });

    test('callbacks belong to the isolate that made them', () async {
      await _agrees(isolateCallbacksDart, '');
    });

    test('ports that C posts to, and native ports', () async {
      // Unmodifiable external data from C can be changed officially.
      await _agrees(
        portsDart,
        portsC,
        deviations: {
          'true [1, 2, 3, 4]\n': 'UnsupportedError\ntrue [9, 2, 3, 4]\n',
        },
      );
    });

    test('handles of the Dart API', () async {
      await _agrees(
        handlesDart,
        handlesC,
        nativeLimit: const Duration(minutes: 2),
      );
    });

    test('errors of the Dart API that end the program', () async {
      await _agrees(fatalDart, handlesC, isLong: true, comparesErrors: true);
      final returned = fatalDart.replaceAll('compilation()', 'print(api())');
      await _agrees(returned, handlesC, isLong: true, comparesErrors: true);
    });

    test('callables bound to the isolate group', () async {
      // The official stable runtime ends the program.
      await _agrees(groupBoundDart, '', comparesFirstError: true);
    });

    for (var seed = 0; seed < 4; seed++) {
      test('random functions, seed $seed', () async {
        final (:c, :dart) = RandomNative(seed).generate('LIBRARY');
        await _agrees(dart, c);
      });
    }
  }, skip: Host.missing);
}

/// The program of #35, which the official stable runtime ends.
const groupBoundDart = '''
import 'dart:ffi';

int next(int x) => x + 1;

void main() {
  final callable = NativeCallable<Int32 Function(Int32)>.isolateGroupBound(
    next,
    exceptionalReturn: 0,
  );
  print(callable.nativeFunction.asFunction<int Function(int)>()(1));
  callable.close();
  print(NativeApi.postCObject != nullptr);
}
''';
