import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart' show Optimization;
import 'package:dartc_compiler/driver.dart';
import 'package:dartc_driver/dartc_driver.dart' show ObjectPlan;
import 'package:test/test.dart';

import '../support/compiler.dart' show load, writePackageSources;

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
  test('explicit roots select their own storage and diagnostics', () async {
    final source = await load('''
int x = 0;
int y = 0;
int first() => x;
int both() => x + y;
int bad = fail();
int fail() => throw 42;
int readBad() => bad;
''');
    final plan = ObjectPlan(
      source.main.units.map((u) => u.ast),
      cExports: const [],
    );
    final compiled = await Future.wait([
      for (final name in ['first', 'both'])
        plan.compile(
          roots: [plan.symbols.keys.singleWhere((d) => d.name == name)],
          includeExports: false,
          simplifies: true,
        ),
    ]);
    for (final index in [1, 0]) {
      final bytes = plan.writeObject(compiled[index]);
      final object = latin1.decode(bytes);
      final section = object.indexOf("${'__data'.padRight(16, '\x00')}__DATA");
      expect(section, greaterThanOrEqualTo(0));
      expect(
        bytes.buffer.asByteData().getUint64(section + 40, Endian.little),
        8 * (index + 1),
      );
      expect(object, isNot(contains('_pthread_mutex_lock')));
    }
    await expectLater(
      plan.compile(
        roots: [plan.symbols.keys.singleWhere((d) => d.name == 'readBad')],
        includeExports: false,
        simplifies: true,
      ),
      throwsA(
        isA<UnsupportedError>().having(
          (error) => error.message,
          'message',
          contains('main.dart:5:11: Not supported yet: initializer of bad'),
        ),
      ),
    );
  });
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
      const owned = {'widen', 'truncate'};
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
      final symbols = latin1.decode(result.bytes);
      expect(symbols, isNot(contains('dartc.bindings\x00')));
      expect(symbols, isNot(contains('l.depth\x00')));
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
      final names = {
        'integer_calls': {
          'step',
          'observedStep',
          'guardedStep',
          'narrowStep',
          'callStep',
          '_countedStep',
          'invocationCount',
          'get:_calls',
          if (!optimized) 'set:_calls',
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
          expect(object.bytes.length, optimized ? 1144 : 1248);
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
