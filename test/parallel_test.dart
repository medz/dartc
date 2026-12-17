@Tags(['native'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';
import 'support/threads.dart';

void main() {
  final probe = ThreadProbe();
  setUpAll(probe.start);
  final observe = probe.observe;
  final parallel = CompileOptions(target: target, parallel: .auto);

  test('the owner sends repeated lines and reports the first error', () async {
    for (final policy in ['0', 'auto', '1,none']) {
      final program = await build(
        'test/parallel/output.dart',
        options: CompileOptions(
          target: target,
          parallel: Parallelism.tryParse(policy)!,
        ),
      );
      // 3, 7, ..., 1611. A ten-digit line fills the first buffer.
      for (final (seed, value) in [('0', 5), ('-1', 4294967294)]) {
        await observe(program, '$value\n' * 403, args: [seed], serial: true);
      }
      for (final (args, error) in [
        (['x'], 'FormatException'),
        (<String>[], 'StateError'),
      ]) {
        expect(await runTestProgram(program, arguments: args), (
          exitCode: 1,
          stdout: '',
          stderr: 'Unhandled exception: $error\n',
        ));
      }
    }
  });

  test('only independent counted loops run on separate workers', () async {
    for (final policy in ['0', 'auto', '1,none']) {
      final program = await build(
        'test/parallel/loops.dart',
        options: CompileOptions(
          target: target,
          parallel: Parallelism.tryParse(policy)!,
        ),
      );
      await observe(
        program,
        '1954913424\n',
        args: ['24000000', '24000001'],
        serial: policy == '0',
      );
      await observe(
        program,
        '1910840427\n',
        args: ['24000000', 'then', '24000001'],
        serial: true,
      );
      await observe(program, '90\n', args: ['-1', '0'], serial: true);
    }
  });

  test('a scalar pair joins or runs serially when starting fails', () async {
    const source = 'test/parallel/pair.dart';
    const output = '4722960623380085505\n';
    final serial = await build(source);
    expect(
      latin1.decode(File(serial).readAsBytesSync()),
      isNot(contains('pthread_create')),
    );
    await observe(serial, output, serial: true);

    final program = '${probe.work.path}/pair', errors = StringBuffer();
    final status = await runCommand(
      [source, '--parallel', '--only-ssa', '-o', program],
      output: StringBuffer(),
      errors: errors,
      sdk: packagedSdkFor,
    );
    expect(status, 0, reason: '$errors');
    for (final (flag, expected) in [('0', serial), ('auto', program)]) {
      final path = '${probe.work.path}/pair-$flag';
      final result = await runCommand(
        [source, '--parallel=$flag', '--only-ssa', '-o', path],
        output: StringBuffer(),
        errors: errors,
        sdk: packagedSdkFor,
      );
      expect(result, 0, reason: '$errors');
      expect(File(path).readAsBytesSync(), File(expected).readAsBytesSync());
    }
    await observe(program, output, cpus: 6, joins: 6);
    await observe(program, output, fail: true);
    await observe(program, '2359680311630391303\n', args: ['one'], joins: 2);
    await observe(program, '686901\n', args: ['one', 'two'], serial: true);
    // All 160 batches share one resident worker until contention retires it.
    for (final load in ['0', '0,1,0']) {
      await observe(
        program,
        '1666686666760000160\n',
        cpus: 1,
        load: load,
        joins: load == '0' ? 1 : 2,
        args: List.filled(12, 'x'),
      );
    }
  });

  test('work follows the available CPUs and survives a failed split', () async {
    const source = 'test/parallel/group.dart';
    const output = '-5212853922793383641\n';
    final program = await build(source, options: parallel);
    await observe(program, output, args: ['250000'], cpus: 1);
    await observe(
      program,
      output,
      args: ['250000'],
      cpus: 1,
      load: 1,
      serial: true,
    );
    await observe(program, output, args: ['250000'], cpus: 3, joins: 3);
    await observe(
      program,
      output,
      args: ['250000'],
      cpus: 8,
      load: 15,
      joins: 4,
    );
    await observe(program, output, args: ['250000'], cpus: 8, lag: true);
    await observe(
      program,
      output,
      args: ['250000'],
      cpus: 3,
      partial: true,
      joins: 2,
    );
    await observe(program, output, args: ['250000'], cpus: 20, joins: 13);

    for (final (policy, busy, idle) in [
      ('2,none', 2, 2),
      ('2,auto', 2, 8),
      ('2,4', 2, 4),
    ]) {
      final path = '${probe.work.path}/$policy';
      final errors = StringBuffer();
      final status = await runCommand(
        [source, '--parallel=$policy', '--only-ssa', '-o', path],
        output: StringBuffer(),
        errors: errors,
        sdk: packagedSdkFor,
      );
      expect(status, 0, reason: '$errors');
      await observe(
        path,
        output,
        args: ['250000'],
        cpus: 1,
        load: 9,
        joins: busy,
      );
      await observe(path, output, args: ['250000'], cpus: 8, joins: idle);
      await observe(
        path,
        output,
        args: ['250000'],
        cpus: 8,
        lag: true,
        joins: 2,
      );
    }
  });

  test('smaller batches reuse helpers and pressure retires them', () async {
    const source = 'test/parallel/batches.dart';
    const output = '-7041138326721916728\n';
    await observe(await build(source), output, serial: true);
    final program = await build(source, options: parallel);
    await observe(program, output, cpus: 7, joins: 7);
    // Load 15 reduces the pool to three. The next large sum adds four.
    await observe(program, output, cpus: 7, load: '0,15,0', joins: 11);
  });

  test('each call owns its local fields and mutable frame storage', () async {
    const source = 'test/parallel/private.dart';
    const output = '1783104163300195777\n';
    await observe(await build(source), output, serial: true);
    final program = await build(
      source,
      options: parallel,
      contract: SsaExecutableContract(
        requiredBodies: {
          (library: File(source).absolute.uri.toString(), name: 'seeded'),
        },
      ),
    );
    await observe(program, output);
    // One reduction can call a second, closed scalar function per term.
    await observe(
      program,
      '1000004500006500033\n',
      args: ['sum'],
      cpus: 8,
      joins: 3,
    );
    await observe(
      program,
      '1500014500040\n',
      args: ['seed', 'bias'],
      cpus: 8,
      joins: 3,
    );
    await observe(
      program,
      '-4447067815576295392\n',
      args: ['fixed', 'and', 'variable'],
    );
  });

  test('a private scalar result can travel through its caller', () async {
    for (final policy in ['0', 'auto', '1,none']) {
      final program = await build(
        'test/parallel/products.dart',
        options: CompileOptions(
          target: target,
          parallel: Parallelism.tryParse(policy)!,
        ),
      );
      await observe(program, '2000002\n', serial: policy == '0');
    }
  });

  for (final (name, output) in [
    (
      'serial',
      '1000003\n2000000\n12\n2000000\n2000012\n2000002\n3\n2000000\n4000012\n5208364583375000\n500000500000\n',
    ),
    ('throws', '17\n'),
  ]) {
    test(
      'dependencies and observable effects keep their order in $name',
      () async {
        final source = 'test/parallel/$name.dart';
        final before = await build(source);
        final after = await build(source, options: parallel);
        expect(File(after).readAsBytesSync(), File(before).readAsBytesSync());
        await observe(after, output, serial: true);
      },
    );
  }
}
