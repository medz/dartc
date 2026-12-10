@TestOn('mac-os')
@Tags(['native', 'smoke'])
@Timeout.factor(6)
library;

import 'dart:io';
import 'dart:math';

import 'package:dartc/compiler_api.dart' show Optimization;
import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

const _path = 'test/driver/ssa_properties_test.dart';
const _min = -9223372036854775808, _max = 9223372036854775807;

final class _Example(
  final int seed,
  final int index,
  final int a,
  final int b,
  final int direction,
  final int effect,
) {
  String get id => '$seed:$index';
  String get call => 'probe($a, $b, $direction, $effect);';
  String get rerun => 'DARTC_VERIFY_SSA=1 DARTC_SSA_CASE=$id dart test $_path';
  int get narrowed => a.toSigned(32);

  List<String> get events {
    final sum = (BigInt.from(a) + BigInt.from(b)).toSigned(64);
    return [
      '${direction < 0 ? a : b}',
      '$effect',
      '$sum',
      '${sum.isNegative ? 1 : 0}',
    ];
  }

  // The sign is tested before the C adapter truncates the 64-bit result.
  String get cResult =>
      BigInt.from(narrowed + (narrowed < 0 ? 3 : 7)).toSigned(32).toString();
}

Iterable<_Example> _examples(int seed) sync* {
  final random = Random(seed);
  int word() => random.nextInt(1 << 32) << 32 | random.nextInt(1 << 32);
  final cases = [
    (_max, 1),
    (_min, -1),
    (-2147483648, 2147483647),
    (2147483647, -2147483648),
    (0, 0),
    for (var i = 0; i < 5; i++) (word(), word()),
  ];
  for (final (i, (a, b)) in cases.indexed) {
    yield _Example(seed, i, a, b, i.isEven ? -1 : 0, 1 + random.nextInt(37));
  }
}

List<_Example> _chosenExamples() {
  if (Platform.environment['DARTC_SSA_CASE'] case final selected?) {
    final seed = int.parse(selected.split(':').first);
    return [_examples(seed).singleWhere((example) => example.id == selected)];
  }
  return [
    for (final seed in [
      58,
      283,
      if (Platform.environment['DARTC_SSA_EXTENDED'] == '1')
        for (var i = 0; i < 24; i++) i,
    ])
      ..._examples(seed),
  ];
}

String _source(Iterable<_Example> examples) =>
    '''
int effects = 0;
int state = initialize();
int skipped = initialize();
int initialize() => effects += 73;
int record(int n) => effects += n;
int first(int value, int observed) => value;
int choose(int a, int b, int n) => n < 0 ? a : b;
int sign(int a, int b) => a + b < 0 ? 1 : 0;

void probe(int a, int b, int n, int effect) {
  print(first(choose(a, b, n), record(effect)));
  print(effects);
  print(a + b);
  print(sign(a, b));
  effects = 0;
}

void main() {
  print(effects);
  skipped = 9;
  print(skipped);
  print(effects);
  print(state);
  print(state);
  print(effects);
  effects = 0;
  print(record(0));
  ${examples.map((example) => example.call).join('\n  ')}
}
''';

const _cEntry = '''
import 'dart:ffi';
import 'package:dartc/interop.dart';

@Export<Int32 Function(Int32)>()
int narrow(int value) => value < 0 ? value + 3 : value + 7;
''';

String _cCaller(Iterable<_Example> examples) =>
    '''
#include "narrow.h"
#include <inttypes.h>
#include <stdio.h>

int main(void) {
${examples.map((example) => '  printf("%" PRId32 "\\n", narrow(${example.narrowed}));').join('\n')}
  return 0;
}
''';

String _dartReplay(_Example example) => _source([example]);

String _cReplay(_Example example) =>
    'narrow.dart\n$_cEntry\ncaller.c\n${_cCaller([example])}';

void _expectOutput(
  Run result,
  List<(String, _Example?)> expected,
  String leg, {
  String Function(_Example) replaySource = _dartReplay,
}) {
  final lines = result.output.split('\n');
  final mismatch = expected.indexed.where((item) {
    final (i, (wanted, _)) = item;
    return lines.elementAtOrNull(i) != wanted;
  }).firstOrNull;
  if (mismatch case (final i, (final wanted, final example))) {
    final got = lines.elementAtOrNull(i);
    final replay = example == null
        ? 'dart test $_path'
        : '${example.rerun}\n${replaySource(example)}';
    fail(
      '$leg: output ${i + 1} was $got, expected $wanted\n'
      'exit ${result.code}\n${result.errors}\n$replay',
    );
  }
  expect(
    (result.code, result.errors, lines.length, lines.last),
    (0, '', expected.length + 1, ''),
    reason: '$leg\ndart test $_path',
  );
}

void main() {
  for (final host in Host.all.where((host) => host.target == .macosArm64)) {
    test(
      'seeded integer programs agree across SSA and native boundaries',
      () async {
        final examples = _chosenExamples();
        final work = writePackageSources({
          'main.dart': _source(examples),
          'narrow.dart': _cEntry,
          'caller.c': _cCaller(examples),
        });
        final main = '${work.path}/main.dart';
        final narrow = '${work.path}/narrow.dart';
        final executable = '${work.path}/program';
        final expected = <(String, _Example?)>[
          for (final event in ['0', '9', '0', '73', '73', '73', '0'])
            (event, null),
          for (final example in examples)
            for (final event in example.events) (event, example),
        ];
        final version = File('src/sdk/std/version').readAsStringSync().trim();
        expect(Platform.version, startsWith('$version '));
        final official = await host.run(
          '$hostSdk/bin/dart',
          arguments: ['run', main],
        );
        _expectOutput(official, expected, 'official Dart');

        for (final simplifies in [false, true]) {
          final errors = StringBuffer();
          final status = await runCommand(
            [
              main,
              '--require-ssa',
              if (!simplifies) '--no-simplify-mir',
              '-o',
              executable,
            ],
            output: StringBuffer(),
            errors: errors,
            sdk: packagedSdkFor,
            executableContract: SsaExecutableContract(
              requiredBodies: {
                for (final name in [
                  'main',
                  'probe',
                  'choose',
                  // The optimized comparison is inlined into probe.
                  if (!simplifies) 'sign',
                  'record',
                ])
                  (library: Uri.file(main).toString(), name: name),
              },
            ),
          );
          final leg = 'MIR optimization $simplifies';
          expect(status, 0, reason: '$leg\n$errors\ndart test $_path');
          _expectOutput(await host.run(executable), expected, leg);

          final object = await compileLibrary(
            narrow,
            .object,
            name: 'narrow.o',
            options: CompileOptions(
              target: host.target,
              experimentalSsa: true,
              optimizations: simplifies ? {...Optimization.values} : {},
            ),
            ssaContract: SsaObjectContract(
              requiredBodies: {
                (library: Uri.file(narrow).toString(), name: 'narrow'),
              },
            ),
          );
          // Both MIR modes emit the same size for this pure SSA object.
          expect(object.bytes.length, 408, reason: 'narrow, $leg');
          final objectFile = File('${work.path}/narrow.o')
            ..writeAsBytesSync(object.bytes);
          final sizes = await Process.run('/usr/bin/size', [
            '-m',
            objectFile.path,
          ]);
          expect(sizes.exitCode, 0, reason: 'narrow, $leg\n${sizes.stderr}');
          expect(
            sizes.stdout,
            contains('Section (__TEXT, __text): 60\n'),
            reason: 'narrow, $leg',
          );
          File('${work.path}/narrow.h').writeAsStringSync(object.header);
          final link = await host.compileC([
            '-Wall',
            '-Werror',
            'caller.c',
            'narrow.o',
            '-o',
            'caller',
          ], work.path);
          expect(link.code, 0, reason: '$leg\n${link.errors}');
          _expectOutput(
            await host.run('${work.path}/caller'),
            [for (final example in examples) (example.cResult, example)],
            'C boundary, $leg',
            replaySource: _cReplay,
          );
        }
      },
    );
  }
}
