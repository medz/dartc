@TestOn('mac-os')
@Tags(['native', 'smoke'])
library;

import 'dart:io';
import 'dart:math';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

/// A program of type tests and casts that [random] chooses, and how many
/// values it selects among by its number of arguments.
(String, int) _heldOut(Random random) {
  final names = ([
    'north',
    'south',
    'east',
    'west',
    'depth',
    'count',
  ]..shuffle(random)).take(2);
  final values = [
    for (final (type, item) in [
      ('int', 'salt'),
      ('String', "'q'"),
      ('int?', 'null'),
      ('num', 'salt'),
      ('List<int>', 'const <int>[]'),
      ('Never', ''),
    ])
      '<$type>[${[for (var i = item.isEmpty ? 0 : 1 + random.nextInt(4); i > 0; i--) item].join(', ')}]',
    'null',
    for (final field in names) '($field: salt)',
  ]..shuffle(random);
  final targets = [
    for (final (base, type, nullable) in [
      ('List', 'int', false),
      ('List', 'int', true),
      ('Iterable', 'num', false),
      ('List', 'String', false),
      ('List', 'int?', false),
      ('List', 'Object', false),
      ('List', 'Object?', false),
      ('List', 'List<num>', false),
    ])
      (
        '$base<$type>${nullable ? '?' : ''}',
        nullable ? 'w == null ? 7 : w.length' : 'w.length',
      ),
    for (final field in names) ('({num $field})', 'w.$field as int'),
    ('Object?', 'w == null ? 7 : 42'),
    ('Null', '7'),
  ]..shuffle(random);
  final selected = [
    for (final (i, value) in values.indexed)
      i + 1 < values.length ? 'index == $i ? $value' : value,
  ].join(' : ');
  return (
    '''
${[for (final (i, (type, payload)) in targets.indexed) '''
int check$i(Object? value) {
  final yes = value is $type ? 1000 : 0;
  final no = value is! $type ? 100 : 0;
  try {
    final w = value as $type;
    return yes + no + ($payload);
  } on TypeError {
    return yes + no - 1;
  }
}
'''].join()}
void main(List<String> args) {
  final index = args.length;
  final salt = index + ${10 + random.nextInt(90)};
  final Object? v = $selected;
  ${[for (var i = 0; i < targets.length; i++) 'print(check$i(v));'].join('\n  ')}
}
''',
    values.length,
  );
}

void main() {
  for (final host in Host.all.where((h) => h.target == .macosArm64)) {
    for (final mir in [false, true]) {
      test(
        'SSA type checks preserve cast values and failures, MIR=$mir',
        () async {
          final path = 'build/test/runtime_types/mir-$mir';
          final args = ['alternate'];
          final oracle = await Process.run(Platform.resolvedExecutable, [
            'test/programs/generics/runtime_type_arguments_survive_calls.dart',
            ...args,
          ]);
          expect(oracle.exitCode, 0, reason: '${oracle.stderr}');
          expect(await host.run('$path/program', arguments: args), (
            code: 0,
            output: oracle.stdout,
            errors: '',
          ));
          expect(File('$path/exercise.o').lengthSync(), mir ? 360 : 400);
          expect(await host.run('$path/caller'), (
            code: 0,
            output: 'ok\n',
            errors: '',
          ));
        },
      );
    }
    test(
      'held-out type tests and casts agree with the official Dart',
      () async {
        // The nightly run draws a new program each time.
        final seed = Platform.environment.containsKey('DARTC_SSA_EXTENDED')
            ? Random().nextInt(1 << 32)
            : 2641135935;
        final (source, count) = _heldOut(Random(seed));
        final work = writeSources({'main.dart': source});
        final main = '${work.path}/main.dart';
        final official = [
          for (var i = 0; i < count; i++)
            await host.run(
              '$hostSdk/bin/dart',
              arguments: ['run', main, ...List.filled(i, 'a')],
            ),
        ];
        for (final simplifies in [false, true]) {
          final report = StringBuffer(), errors = StringBuffer();
          final executable = '${work.path}/program-$simplifies';
          final status = await runCommand(
            [
              main,
              '--require-ssa',
              '--report-backend',
              if (!simplifies) '--no-simplify-mir',
              '-o',
              executable,
            ],
            output: report,
            errors: errors,
            sdk: packagedSdkFor,
          );
          final leg = 'seed $seed, MIR optimization $simplifies';
          expect(
            (status, '$report'),
            (0, 'backend=ssa target=macos-arm64\n'),
            reason: '$leg\n$errors',
          );
          for (var i = 0; i < count; i++) {
            final run = await host.run(
              executable,
              arguments: List.filled(i, 'a'),
            );
            expect(
              run,
              official[i],
              reason: '$leg, $i arguments\n$source',
            );
          }
        }
      },
    );
  }
}
