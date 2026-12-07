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

/// Programs with a C caller, and what it prints for each case.
final _programs = {
  // The SSA compiler builds all of it.
  'integer_steps': [for (final (x, _, step) in _cases) '$x $step $step'],
  // The existing compiler builds what writes a variable, converts 32-bit
  // values and catches, and calls the rest.
  'integer_calls': [
    for (final (_, _, step) in _cases) '$step $step $step',
    'calls=${_cases.length}',
    // The sum 2147483648 does not fit 32 bits.
    'narrow=-2147483648 2',
  ],
};

void main() {
  for (final host in Host.all.where((host) => host.target == .macosArm64)) {
    for (final MapEntry(key: name, value: expected) in _programs.entries) {
      for (final optimized in [false, true]) {
        test('C calls $name, optimized=$optimized', () async {
          final work = writeSources({});
          final made = await compileLibrary(
            'test/driver/$name.dart',
            .object,
            name: '${work.path}/$name.o',
            options: CompileOptions(
              target: host.target,
              experimentalSsa: true,
              optimizations: optimized ? {...Optimization.values} : {},
            ),
          );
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
          expect(run.output.trimRight().split('\n'), expected);
        });
      }
    }
  }
}
