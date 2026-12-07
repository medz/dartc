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
  'integer_steps': (
    allowsLegacy: false,
    bodies: const {'identity', 'step', 'callStep'},
    plainOnly: const <String>{},
    output: [for (final (x, _, step) in _cases) '$x $step $step'],
    bytes: (plain: 464, optimized: 424),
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
    bytes: (plain: 600, optimized: 520),
  ),
  'integer_calls': (
    allowsLegacy: true,
    // narrowStep's Dart body is new; the Int32 C adapter is not.
    bodies: const {'step', 'callStep', 'narrowStep'},
    plainOnly: const {'identity'},
    output: [
      for (final (_, _, step) in _cases) '$step $step $step',
      'calls=${_cases.length}',
      // The sum 2147483648 does not fit 32 bits.
      'narrow=-2147483648 2',
    ],
    bytes: null,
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
  const mixed = 'test/driver/integer_calls.dart';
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
      bodies: const {'step'},
      allowsLegacy: false,
      options: ssa,
      message: 'must not generate legacy machine code',
    ),
    (
      path: mixed,
      bodies: const {'_countedStep'},
      allowsLegacy: true,
      options: ssa,
      message: 'did not emit _countedStep',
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
    for (final MapEntry(key: name, value: fixture) in _programs.entries) {
      for (final optimized in [false, true]) {
        test('C calls $name, optimized=$optimized', () async {
          final work = writeSources({});
          final path = 'test/driver/$name.dart';
          final made = await compileLibrary(
            path,
            .object,
            name: '${work.path}/$name.o',
            options: CompileOptions(
              target: host.target,
              experimentalSsa: true,
              optimizations: optimized ? {...Optimization.values} : {},
            ),
            ssaContract: _contract(path, {
              ...fixture.bodies,
              if (!optimized) ...fixture.plainOnly,
            }, allowsLegacy: fixture.allowsLegacy),
          );
          if (fixture.bytes case final bytes?) {
            expect(
              made.bytes.length,
              optimized ? bytes.optimized : bytes.plain,
            );
          }
          File('${work.path}/$name.o').writeAsBytesSync(made.bytes);
          File('${work.path}/$name.h').writeAsStringSync(made.header);
          final built = host.compileC([
            '-Wall',
            '-Werror',
            '-I.',
            File('test/driver/$name.c').absolute.path,
            '$name.o',
            '-o',
            'caller',
          ], work.path);
          expect(built.exitCode, 0, reason: '${built.stderr}');
          final run = await host.run(
            '${work.path}/caller',
            arguments: [
              for (final (x, y, _) in _cases) ...['$x', '$y'],
            ],
          );
          expect(run.code, 0, reason: run.errors);
          expect(run.output.trimRight().split('\n'), fixture.output);
        });
      }
    }
  }
}
