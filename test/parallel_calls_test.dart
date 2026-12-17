@Tags(['native'])
library;

import 'dart:io';

import 'package:dartc_runtime/dartc_runtime.dart' show moveMemory;
import 'package:test/test.dart';

import 'support/compile.dart';
import 'support/threads.dart';

void main() {
  final probe = ThreadProbe();
  setUpAll(probe.start);
  final observe = probe.observe;
  final parallel = CompileOptions(target: target, parallel: .auto);

  test('allocation and reference stores stay with the owner', () async {
    final program = await buildMixed('test/crossing/heap.dart', {
      'combine',
      'update',
      'first',
    }, options: parallel);
    await observe(program, '16809984\n', cpus: 8, serial: true);
  });

  test(
    'unknown callees run on the owner and separate independent calls',
    () async {
      for (final policy in [
        Parallelism.off,
        Parallelism.auto,
        Parallelism(1, maximum: 1),
      ]) {
        final exe = await buildMixed(
          'test/parallel/owner.dart',
          {'mix', 'ordered', 'together'},
          calledFromLegacy: {'ordered', 'together'},
          callsToLegacy: {('ordered', 'foreign'), ('together', 'foreign')},
          options: CompileOptions(target: target, parallel: policy),
        );
        await observe(exe, '204\n7\n', serial: policy == Parallelism.off);
        await observe(exe, '222\n23\n', args: ['ordered'], serial: true);
      }
    },
  );

  test('a mixed caller holds references across a scalar join', () async {
    final program = await buildMixed('test/crossing/values.dart', {
      'choose',
    }, options: parallel);
    await observe(program, 'ok\n', args: ['parallel']);
  });

  test('a mixed caller reaches two independent multi-argument calls', () async {
    for (final options in [null, parallel]) {
      final program = await buildMixed(
        'test/parallel/mixed.dart',
        {'mix', 'pair'},
        calledFromLegacy: {'pair'},
        options: options,
      );
      await observe(program, '3360142687732073475\n', serial: options == null);
    }
  });

  test(
    'a mixed call keeps the unchecked stack bound after scheduling',
    () async {
      final input = File('${probe.work.path}/wide.dart');
      final terms = [for (var i = 1; i <= 64; i++) 'mix(n, $i)'];
      String source(String conversion) =>
          '''
int mix(int n, int h) {
  if (n < 1) return h;
  return mix(n - 1, h * 31 + n);
}
int wide(int n) => ${terms.join(' + ')};
void main() {
  for (var i = 0; i < 1; i++) print(wide(250000 + i)$conversion);
}
''';
      await input.writeAsString(source(''));
      await observe(
        await build(input.resolveSymbolicLinksSync(), options: parallel),
        '6026643383569069600\n',
        joins: 2,
      );
      final mixed = File('${probe.work.path}/mixed.dart');
      await mixed.writeAsString(source('.toRadixString(10)'));
      final program = await buildMixed(
        mixed.resolveSymbolicLinksSync(),
        {'wide', 'mix'},
        calledFromLegacy: {'wide'},
        options: parallel,
      );
      await observe(program, '6026643383569069600\n', serial: true);
    },
  );

  test('only disjoint internal byte ranges can be split', () async {
    Future<String> compile(String name) => buildMixed(
      'test/parallel/$name.dart',
      {},
      services: {moveMemory},
      options: parallel,
    );
    final program = await compile('transfer');
    await observe(program, '4\n', cpus: 8, joins: 3);
    await observe(program, '4\n', args: ['overlap'], serial: true);
    await observe(await compile('outside'), '130\n', serial: true);
  });

  test(
    'only the independent double calls start a worker in a C export',
    () async {
      final source = File('test/parallel/roots.dart').absolute;
      final library = '${probe.work.path}/roots.o';
      final (:bytes, :header) = await buildLibrary(
        source.path,
        .object,
        await packagedSdk(target),
        name: library,
        options: parallel,
        ssaContract: SsaObjectContract(
          requiredBodies: {
            for (final name in ['walk', 'root', 'dependent', 'independent'])
              (library: source.uri.toString(), name: name),
          },
        ),
      );
      File(library).writeAsBytesSync(bytes);
      File('${probe.work.path}/roots.h').writeAsStringSync(header);
      final caller = '${probe.work.path}/caller';
      final cc = await Process.run('cc', [
        '-Wall',
        '-Werror',
        '-iquote',
        probe.work.path,
        'test/parallel/roots.c',
        library,
        '-pthread',
        '-o',
        caller,
      ]);
      expect(cc.exitCode, 0, reason: '${cc.stderr}');
      await observe(caller, '16 9\n');
      await observe(caller, '16 9\n', fail: true);
    },
  );
}
