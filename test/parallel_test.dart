@Tags(['native'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  late Directory work;
  late String probe;
  final parallel = CompileOptions(target: target, parallel: true);
  setUpAll(() async {
    work = Directory.systemTemp.createTempSync('dartc-parallel-');
    probe = '${work.path}/observe.${Platform.isMacOS ? 'dylib' : 'so'}';
    final cc = await Process.run('cc', [
      '-Wall',
      '-Werror',
      if (Platform.isMacOS) '-dynamiclib' else ...['-shared', '-fPIC'],
      'test/parallel/observe.c',
      if (Platform.isLinux) ...['-ldl', '-pthread'],
      '-o',
      probe,
    ]);
    expect(cc.exitCode, 0, reason: '${cc.stderr}');
  });
  tearDownAll(() => work.deleteSync(recursive: true));

  Future<void> observe(
    String program,
    String output, {
    List<String> args = const [],
    bool fail = false,
    bool serial = false,
  }) async {
    final result = await Process.run(
      program,
      args,
      environment: {
        Platform.isMacOS ? 'DYLD_INSERT_LIBRARIES' : 'LD_PRELOAD': probe,
        if (fail) 'FAIL_CREATE': '1',
      },
    );
    expect(
      (result.exitCode, result.stdout),
      (0, output),
      reason: '${result.stderr}',
    );
    if (serial || fail) {
      expect(result.stderr, fail ? 'create failed\n' : '');
    } else {
      // Distinct OS threads each did work. Timing the overlap belongs in bench.
      expect(result.stderr, matches(r'^joined [1-9]\d* [1-9]\d* [1-9]\d*\n$'));
    }
  }

  test('a scalar pair joins or runs serially when starting fails', () async {
    const source = 'test/parallel/pair.dart';
    const output = '4722960623380085505\n';
    final serial = await build(source);
    expect(
      latin1.decode(File(serial).readAsBytesSync()),
      isNot(contains('pthread_create')),
    );
    await observe(serial, output, serial: true);

    final program = '${work.path}/pair', errors = StringBuffer();
    final status = await runCommand(
      [source, '--parallel', '--require-ssa', '--workers=2', '-o', program],
      output: StringBuffer(),
      errors: errors,
      sdk: packagedSdkFor,
    );
    expect(status, 0, reason: '$errors');
    await observe(program, output);
    await observe(program, output, fail: true);
    await observe(
      program,
      '2359680311630391303\n',
      args: ['one'],
      serial: true,
    );
    await observe(program, '686901\n', args: ['one', 'two'], serial: true);
    final single = await build(
      source,
      options: CompileOptions(target: target, parallel: true, workers: 1),
    );
    expect(File(single).readAsBytesSync(), File(program).readAsBytesSync());
  });

  test('each call owns its local fields and mutable frame storage', () async {
    const source = 'test/parallel/private.dart';
    const output = '1000001000001\n';
    await observe(await build(source), output, serial: true);
    await observe(await build(source, options: parallel), output);
  });

  for (final (name, output) in [
    (
      'serial',
      '1000003\n2000000\n12\n2000000\n2000012\n2000002\n3\n2000000\n4000012\n',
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

  test('a mixed caller reaches two independent multi-argument calls', () async {
    final program = await buildMixed('test/parallel/mixed.dart', {
      'mix',
      'pair',
    }, options: parallel);
    await observe(program, '3360142687732073475\n');
  });

  test(
    'only the independent double calls start a worker in a C export',
    () async {
      final source = File('test/parallel/roots.dart').absolute;
      final library = '${work.path}/roots.o';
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
      File('${work.path}/roots.h').writeAsStringSync(header);
      final caller = '${work.path}/caller';
      final cc = await Process.run('cc', [
        '-Wall',
        '-Werror',
        '-iquote',
        work.path,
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
