import 'dart:convert';
import 'dart:io';

import 'package:dartc/compiler_api.dart' show Optimization;
import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

void main() {
  for (final optimized in [false, true]) {
    test('integer library owns the C entries, MIR=$optimized', () async {
      const names = {
        'integer_calls': {
          'step',
          'observedStep',
          'guardedStep',
          'narrowStep',
          'callStep',
          '_countedStep',
          'invocationCount',
          'get:_calls',
          'set:_calls',
        },
        'integer_registers': {'signedWords', 'waitForNonnegative'},
      };
      for (final MapEntry(key: name, value: bodies) in names.entries) {
        final path = 'test/driver/$name.dart';
        final library = File(path).absolute.uri.toString();
        final object = await compileLibrary(
          path,
          .object,
          name: '$name.o',
          options: CompileOptions(
            target: .macosArm64,
            experimentalSsa: true,
            optimizations: optimized ? {...Optimization.values} : {},
          ),
          ssaContract: SsaObjectContract(
            requiredBodies: {
              for (final body in bodies) (library: library, name: body),
            },
          ),
        );
        if (name == 'integer_calls') {
          expect(object.bytes.length, optimized ? 1200 : 1248);
        }
        // A non-returning export can block another call even without Dart storage.
        final symbols = latin1.decode(object.bytes);
        expect(symbols, contains('_pthread_mutex_lock'));
        expect(symbols, contains('_pthread_mutex_unlock'));
      }
    });
  }
}
