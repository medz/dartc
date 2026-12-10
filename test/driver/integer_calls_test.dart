@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(6)
library;

import 'dart:io';

import 'package:dartc/compiler_api.dart' show Optimization;
import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

const _min = -9223372036854775808, _max = 9223372036854775807;

// As test/programs/values/integers_wrap_in_a_called_step.dart observes.
const _cases = [
  (3, 4, 7),
  (-6, 2, 2),
  (-2, 2, 0),
  (0, 0, 0),
  (_max, 0, _max),
  (_min, 0, 0),
  (_max, 1, 1),
  (_min, -1, _max),
];

/// Which bodies the new backend must emit, what the C caller prints, and the
/// bytes of an object the new backend writes alone. A mixed object carries the
/// existing compiler's runtime, so its bytes are not recorded.
final _programs = {
  'integer_non_tail': (
    allowsLegacy: false,
    bodies: const {'sample'},
    plainOnly: const {'_sum'},
    output: [for (final (_, y, _) in _cases) '$y'],
    bytes: (plain: 400, optimized: 360),
  ),
  'integer_sign': (
    allowsLegacy: false,
    bodies: const {'_increment', '_nextOr', 'signChecks'},
    plainOnly: const <String>{},
    output: const ['4', '3', '2', '2', '4', '3', '3', '12'],
    bytes: (plain: 552, optimized: 544),
  ),
  'integer_forwarding': (
    allowsLegacy: false,
    bodies: const {'observe', '_argument'},
    plainOnly: const {'_second', '_choose'},
    output: const ['3', '-6', '2', '0', '$_max', '$_min', '1', '-1'],
    bytes: (plain: 600, optimized: 496),
  ),
  'integer_bindings': (
    allowsLegacy: false,
    bodies: const {
      'sample',
      'replaceSkipped',
      'addToSum',
      '_seed',
      '_initializeNested',
      'get:_first',
      'get:_skipped',
      'set:_skipped',
      'get:_nested',
      'set:_nested',
      'get:_runs',
      'get:_visits',
    },
    plainOnly: const {'set:_runs', 'set:_visits', 'get:_sum', 'set:_sum'},
    output: const ['runs=2 nested=75 visits=2 sum=8000'],
    bytes: (plain: 2272, optimized: 2008),
  ),
  'integer_registers': (
    allowsLegacy: false,
    bodies: const {'signedWords', 'waitForNonnegative'},
    plainOnly: const <String>{},
    output: const ['-6442450946 41'],
    bytes: (plain: 1032, optimized: 1032),
  ),
  'integer_admission': (
    allowsLegacy: true,
    bodies: const {'independent'},
    plainOnly: const <String>{},
    output: const ['nested=7 outer=14 other=42 early=0'],
    bytes: null,
  ),
  'integer_events': (
    allowsLegacy: true,
    bodies: const {'twice'},
    plainOnly: const <String>{},
    output: const ['nested=71 drained=1'],
    bytes: null,
  ),
  'integer_catches': (
    allowsLegacy: true,
    bodies: const {'widen', 'truncate'},
    plainOnly: const {'_sum'},
    output: const ['normal=13 caught=993 changes=2'],
    bytes: null,
  ),
  'integer_calls': (
    allowsLegacy: false,
    bodies: const {
      'step',
      'callStep',
      'narrowStep',
      'guardedStep',
      'observedStep',
      '_countedStep',
      'invocationCount',
      'get:_calls',
    },
    plainOnly: const {'identity', 'set:_calls'},
    output: [
      for (final (_, _, step) in _cases) '$step $step $step',
      'calls=${_cases.length}',
      // The sum 2147483648 does not fit 32 bits.
      'narrow=-2147483648 2',
    ],
    bytes: (plain: 1248, optimized: 1144),
  ),
};

SsaObjectContract _contract(
  String path,
  Set<String> names, {
  bool allowsLegacy = false,
}) {
  final library = '${File(path).absolute.uri}';
  return SsaObjectContract(
    requiredBodies: {for (final name in names) (library: library, name: name)},
    allowsLegacy: allowsLegacy,
  );
}

void _rejected(Host host) {
  const pure = 'test/driver/integer_steps.dart';
  const mixed = 'test/driver/integer_catches.dart';
  final ssa = CompileOptions(target: host.target, experimentalSsa: true);
  final cases = [
    (
      path: pure,
      bodies: const {'step'},
      allowsLegacy: false,
      options: CompileOptions(target: host.target),
      message: 'must enter the new backend',
    ),
    (
      path: mixed,
      bodies: const {'widen'},
      allowsLegacy: false,
      options: ssa,
      message: 'must not generate legacy machine code',
    ),
    (
      path: mixed,
      bodies: const {'catchValue'},
      allowsLegacy: true,
      options: ssa,
      message: 'did not emit catchValue',
    ),
  ];
  for (final (:path, :bodies, :allowsLegacy, :options, :message) in cases) {
    test('rejects an object that $message', () async {
      await expectLater(
        compileLibrary(
          path,
          .object,
          name: 'rejected.o',
          options: options,
          ssaContract: _contract(path, bodies, allowsLegacy: allowsLegacy),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains(message),
          ),
        ),
      );
    });
  }
}

void main() {
  for (final host in Host.all.where((host) => host.target == .macosArm64)) {
    _rejected(host);
    test(
      'C calls step directly and through a Dart caller on overflow',
      () async {
        for (final optimized in [false, true]) {
          final path = 'build/test/integer_steps/mir-$optimized';
          expect(
            File('$path/integer_steps.o').lengthSync(),
            optimized ? 424 : 464,
          );
          final run = await host.run(
            '$path/caller',
            arguments: [
              for (final (x, y, _) in _cases) ...['$x', '$y'],
            ],
          );
          expect(
            (run.code, run.output, run.errors),
            (
              0,
              [for (final (x, _, step) in _cases) '$x $step $step\n'].join(),
              '',
            ),
          );
        }
      },
      tags: 'smoke',
    );
    test('a deep caller keeps stack checks above a guarded body', () async {
      const depth = 512;
      final work = writePackageSources({
        'api.dart':
            '''
import 'dart:ffi';
import 'package:dartc/interop.dart';
int f0(int n) => guarded(n);
${[for (var n = 1; n <= depth; n++) 'int f$n(int value) => f${n - 1}(value) + 1;'].join('\n')}
int guarded(int n) {
  try { return n + 1; } on StackOverflowError { return -1; }
}
@Export<Int64 Function(Int64)>()
int sample(int n) => f$depth(n);
''',
      });
      final api = File('${work.path}/api.dart');
      final emitted = <String>{};
      await compileLibrary(
        api.path,
        .object,
        name: 'api.o',
        options: CompileOptions(target: host.target, experimentalSsa: true),
        ssaContract: SsaObjectContract(
          requiredBodies: {(library: api.uri.toString(), name: 'guarded')},
          allowsLegacy: true,
          onBatch: (_, fragments) {
            emitted.addAll(fragments.map((f) => f.symbol.split('.').last));
          },
        ),
      );
      expect(emitted, isNot(contains('f$depth')));
    });
    for (final MapEntry(key: name, value: fixture) in _programs.entries) {
      for (final optimized in [false, true]) {
        for (final (kind, ssa) in [
          (LibraryKind.object, true),
          if (name == 'integer_calls') ...[
            (LibraryKind.object, false),
            (LibraryKind.static, false),
            (LibraryKind.static, true),
          ],
        ]) {
          test(
            'C calls $name from ${kind.name}, SSA=$ssa, optimized=$optimized',
            () async {
              final work = writeSources({});
              final path = 'test/driver/$name.dart';
              final file = kind == LibraryKind.object ? '$name.o' : '$name.a';
              final made = await compileLibrary(
                path,
                kind,
                name: '${work.path}/$file',
                options: CompileOptions(
                  target: host.target,
                  experimentalSsa: ssa,
                  optimizations: optimized ? {...Optimization.values} : {},
                ),
                ssaContract: ssa
                    ? _contract(path, {
                        ...fixture.bodies,
                        if (!optimized) ...fixture.plainOnly,
                      }, allowsLegacy: fixture.allowsLegacy)
                    : null,
              );
              if (fixture.bytes case final bytes?
                  when ssa && kind == LibraryKind.object) {
                expect(
                  made.bytes.length,
                  optimized ? bytes.optimized : bytes.plain,
                );
              }
              File('${work.path}/$file').writeAsBytesSync(made.bytes);
              File('${work.path}/$name.h').writeAsStringSync(made.header);
              final built = await host.compileC([
                '-Wall',
                '-Werror',
                '-I.',
                File('test/driver/$name.c').absolute.path,
                file,
                '-o',
                'caller',
              ], work.path);
              expect(built.code, 0, reason: built.errors);
              final run = await host.run(
                '${work.path}/caller',
                arguments: [
                  for (final (x, y, _) in _cases) ...['$x', '$y'],
                ],
              );
              expect(run.code, 0, reason: run.errors);
              expect(run.output.trimRight().split('\n'), fixture.output);
            },
            tags: name == 'integer_non_tail' ? 'smoke' : null,
          );
        }
      }
    }
  }
}
