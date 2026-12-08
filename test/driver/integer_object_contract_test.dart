import 'dart:convert';
import 'dart:io';

import 'package:dartc/compiler_api.dart' show Optimization;
import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart' show writePackageSources;

SsaObjectContract _contract(
  String path,
  Set<String> bodies, {
  bool mixed = false,
}) {
  final library = File(path).absolute.uri.toString();
  return SsaObjectContract(
    requiredBodies: {for (final body in bodies) (library: library, name: body)},
    allowsLegacy: mixed,
  );
}

void main() {
  const target = CompileOptions(target: .macosArm64);
  const ssa = CompileOptions(target: .macosArm64, experimentalSsa: true);
  for (final kind in [LibraryKind.object, LibraryKind.static]) {
    test('default ${kind.name} rejects an SSA ownership contract', () async {
      const path = 'test/driver/integer_calls.dart';
      final plain = await compileLibrary(
        path,
        kind,
        name: 'calls',
        options: target,
      );
      // The default depth is a word in the isolate, without its own symbol.
      final symbols = latin1.decode(plain.bytes);
      expect(symbols, contains('l.isolate\x00'));
      expect(symbols, isNot(contains('l.depth\x00')));
      await expectLater(
        compileLibrary(
          path,
          kind,
          name: 'calls',
          options: target,
          ssaContract: _contract(path, {'_countedStep'}),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('must enter the new backend'),
          ),
        ),
      );
    });

    test('explicit SSA mixes a catching C export into ${kind.name}', () async {
      const path = 'test/driver/integer_catches.dart';
      const owned = {
        'widen',
        'truncate',
        'changes',
        'get:_changes',
        'set:_changes',
      };
      await expectLater(
        compileLibrary(
          path,
          kind,
          name: 'catches',
          options: ssa,
          ssaContract: _contract(path, owned),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('must not generate legacy'),
          ),
        ),
      );
      final result = await compileLibrary(
        path,
        kind,
        name: 'catches',
        options: ssa,
        ssaContract: _contract(path, owned, mixed: true),
      );
      expect(latin1.decode(result.bytes), contains('l.depth\x00'));
      expect(result.header, contains('catchValue('));
      expect(result.header, contains('wide('));
    });
  }

  for (final optimized in [false, true]) {
    test(
      'recursive C entry preserves the equal-argument case, MIR=$optimized',
      () async {
        for (final (body, needsLock) in [
          ('if (b < a) return choose(a, a); return b + offset;', false),
          ('if (b < a) return a + offset; return choose(b, a);', true),
        ]) {
          final work = writePackageSources({
            'entry.dart':
                '''
import 'dart:ffi';
import 'package:dartc/interop.dart';
const offset = 3 - 8;
@Export<Int64 Function(Int64, Int64)>()
int choose(int a, int b) { $body }
''',
          });
          final path = '${work.path}/entry.dart';
          final object = await compileLibrary(
            path,
            .object,
            name: 'entry.o',
            options: CompileOptions(
              target: .macosArm64,
              experimentalSsa: true,
              optimizations: optimized ? {...Optimization.values} : {},
            ),
            ssaContract: _contract(path, {'choose'}),
          );
          final symbols = latin1.decode(object.bytes);
          expect(symbols.contains('_pthread_mutex_lock'), needsLock);
        }
      },
    );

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
        final options = CompileOptions(
          target: .macosArm64,
          experimentalSsa: true,
          optimizations: optimized ? {...Optimization.values} : {},
        );
        final contract = _contract(path, bodies);
        final object = await compileLibrary(
          path,
          .object,
          name: '$name.o',
          options: options,
          ssaContract: contract,
        );
        final symbols = latin1.decode(object.bytes);
        if (name == 'integer_calls') {
          expect(object.bytes.length, optimized ? 1200 : 1248);
          final archive = await compileLibrary(
            path,
            .static,
            name: '$name.a',
            options: options,
            ssaContract: contract,
          );
          expect(archive.header, object.header);
          final contents = latin1.decode(archive.bytes);
          expect(contents, startsWith('!<arch>\n'));
          expect(contents, endsWith(symbols));
        }
        // A non-returning export can block another call even without Dart storage.
        expect(symbols, contains('_pthread_mutex_lock'));
        expect(symbols, contains('_pthread_mutex_unlock'));
      }
    });
  }
}
