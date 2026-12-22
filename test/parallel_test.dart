@Tags(['native'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  setUpAll(setUpFixtures);
  late Directory work;
  late String probe;
  late String trace;

  setUpAll(() async {
    work = Directory.systemTemp.createTempSync('dartc-parallel-');
    addTearDown(() => work.deleteSync(recursive: true));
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
    if (Platform.isLinux) trace = await buildTrace(work.path);
  });

  Future<void> observe(
    String program,
    String output, {
    List<String> args = const [],
    bool fail = false,
    bool serial = false,
    int cpus = 2,
    String? online,
    int? joins,
    int? failsAt,
    Object? load,
    bool lag = false,
    bool foreign = false,
  }) async {
    final kernel = Platform.isLinux;
    final result = await runTestProgram(
      kernel ? trace : program,
      arguments: [if (kernel) program, ...args],
      environment: {
        if (Platform.isMacOS)
          'DYLD_INSERT_LIBRARIES': probe
        // Only the explicit process lookup needs the fixture's C symbols.
        else if (foreign)
          'TEST_LIBRARY': probe,
        'TEST_CPUS': '$cpus',
        'TEST_ONLINE': ?online,
        if (load != null) 'TEST_LOAD': '$load',
        if (lag) 'TEST_LAG': '1',
        if (fail) 'FAIL_CREATE': '1',
        if (failsAt != null) 'FAIL_CREATE': '$failsAt',
      },
    );
    if (result == null) return;
    expect(
      (result.exitCode, result.stdout),
      (0, output),
      reason: result.stderr,
    );
    if (serial || fail) {
      expect(result.stderr, fail ? 'create failed\n' : '');
    } else {
      // Distinct OS threads each did work. Timing the overlap belongs in bench.
      final lines = LineSplitter.split(result.stderr).toList();
      if (failsAt != null) expect(lines.remove('create failed'), isTrue);
      expect(lines, hasLength(joins ?? 1));
      expect(
        lines,
        everyElement(matches(r'^joined [1-9]\d* [1-9]\d* [1-9]\d*$')),
      );
    }
  }

  Future<String> compileWithFlag(String source, String flag) async {
    final path = '${work.path}/$flag';
    final result = await command([source, flag, '--only-ssa', '-o', path]);
    expect(result.code, 0, reason: result.errors);
    return path;
  }

  final policies = [
    for (final policy in ['0', 'auto', '1,none'])
      (
        CompileOptions(target: target, parallel: Parallelism.tryParse(policy)!),
        policy == '0',
      ),
  ];
  final parallel = CompileOptions(target: target, parallel: .auto);

  test('the owner sends repeated lines and reports the first error', () async {
    for (final (options, _) in policies) {
      final program = await build(
        'test/parallel/output.dart',
        options: options,
      );
      // 3, 7, ..., 1611. A ten-digit line fills the first buffer.
      for (final (seed, value) in [('0', 5), ('-1', 4294967294)]) {
        await observe(program, '$value\n' * 403, args: [seed], serial: true);
      }
      for (final (args, error) in [
        (['x'], 'FormatException: '),
        (<String>[], 'Bad state: '),
      ]) {
        // dartc reports the first uncaught failure on stderr. Its punctuation
        // and the rendering of a stack trace are not language requirements.
        final run = (await runTestProgram(program, arguments: args))!;
        expect((run.exitCode, run.stdout), (1, ''));
        expect(run.stderr, contains(error));
      }
    }
  });

  test(
    'independent calls can carry doubles through numeric services',
    () async {
      for (final (options, serial) in policies) {
        final program = await build(
          'test/parallel/powers.dart',
          options: options,
        );
        // The two calls return 1/2 and 2. Chaining them takes an odd
        // number of reciprocals and must stay on the originating thread.
        await observe(program, '0.25\n', args: ['350001'], serial: serial);
        await observe(program, '0.5\n', args: ['350001', 'then'], serial: true);
      }
    },
  );

  test('residue tests can branch inside independent counted loops', () async {
    for (final (options, serial) in policies) {
      final program = await build(
        'test/parallel/intervals.dart',
        options: options,
      );
      // In -8..7, 1 and 6 have remainder 1. The Euclidean residue 1.5
      // occurs for -6, -1 and 4. Each full period therefore adds five.
      await observe(program, '655360\n', args: ['1048576'], serial: serial);
      await observe(
        program,
        '430080\n',
        args: ['1048576', 'then'],
        serial: true,
      );
    }
  });

  test('only independent counted loops run on separate workers', () async {
    for (final (options, serial) in policies) {
      final program = await build('test/parallel/loops.dart', options: options);
      await observe(
        program,
        '1954913424\n',
        args: ['24000000', '24000001'],
        serial: serial,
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

  test('the elements of a list can be computed on a worker', () async {
    const source = 'test/parallel/elements.dart', n = '24000000';
    for (final (options, serial) in policies) {
      final program = await build(source, options: options);
      await observe(program, '1954913424\n', args: [n], serial: serial);
      // Each append ends the group, and the last store fails.
      const output = '2 1954913424\n';
      await observe(program, output, args: [n, 'then'], serial: true);
    }
  });

  test('independent sums share the work wherever they stand', () async {
    const sum = '1954913424';
    for (final (options, serial) in policies) {
      final program = await build(
        'test/parallel/contexts.dart',
        options: options,
      );
      for (final MapEntry(key: name, value: lines) in {
        'widened': ['[$sum]'],
        'prefixes': ['match 1', 'false'],
        'iterated': ['move 2', sum],
        'literal':
            ['if', 'move 2', 'move 1', 'move 0', 'last'] + ['[$sum, 1, 0, 0]'],
        'keys': ['{1}', '{1, 2}', sum],
        'text': ['text 1', 'text 2', '<1>$sum <2>'],
        'drawn': [sum, 'true'],
        'thrown': [sum, 'true', 'text 3', '<3>'],
        'yielded': ['step', sum],
        'awaited': ['caller', 'finally', sum],
        'streamed': ['step', sum, 'finally'],
        'zoned': ['> turn', '> $sum', '> next', '> timer'],
        'ordered': ['between', sum],
      }.entries) {
        await observe(
          program,
          '${lines.join('\n')}\n',
          args: [name, '24000000'],
          serial: serial || name == 'ordered',
        );
      }
    }
  });

  test('independent loops overlap between the effects of a library', () async {
    // The loops contribute 1954913424 to each.
    const sum = 1954913424;
    for (final (options, serial) in policies) {
      final program = await build(
        'test/parallel/services.dart',
        options: options,
      );
      for (final MapEntry(key: service, value: output) in {
        'base': '$sum true true',
        'bytes':
            '[1, 2, 1, 2, 3, 4, 7, 8]\n'
            '$sum [1, 2, 10, 11, 12, 13, 14, 15]',
        'files': '$sum netwo 6\nclosed',
        'text': '$sum a\u20ac\n1',
        'json': '[0, a, 1, null] [1, {a: $sum}]\n4',
        'weak': '$sum true kept',
        'processes': '$sum sent 0',
        'sockets': '$sum onetwo',
        'changes': '$sum watched/new 0',
        'compression': '$sum onetwo\ndamaged',
        'tracing': '$sum [sum, error]',
        'throws': '[first, $sum, second] false true',
      }.entries) {
        await observe(
          program,
          '$output\n',
          args: [service, '24000000'],
          serial: serial,
        );
      }
    }
    // The program holds most of the libraries, and is built three times.
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('every kind of counted loop runs on a worker', () async {
    for (final (options, serial) in policies) {
      final program = await build(
        'test/parallel/whiles.dart',
        options: options,
      );
      // A while, a do and a for left by its break compute the same sums.
      for (final kind in ['0', '1', '2']) {
        await observe(
          program,
          '1954913424\n',
          args: [kind, '24000000', '24000001'],
          serial: serial,
        );
      }
      // Nothing bounds the step counter's iterations.
      await observe(
        program,
        '1656\n',
        args: ['3', '837799', '9780657630'],
        serial: true,
      );
    }
  });

  test('a secure session stays in order beside work on a worker', () async {
    final (chain, key) = ('${work.path}/chain', '${work.path}/key');
    const request = 'req -x509 -newkey rsa:2048 -nodes -subj /CN=localhost';
    final files = [...request.split(' '), '-keyout', key, '-out', chain];
    final made = await Process.run('openssl', files);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    await observe(
      await build('test/parallel/secure.dart', options: parallel),
      'judged accepted 24000000 3 end [1954913424, 50049939]\n',
      args: [chain, key, '24000000'],
    );
  });

  test('scalar C calls stay ordered on the owner across a join', () async {
    const source = 'test/parallel/foreign.dart';
    for (final (options, serial) in policies) {
      final program = await build(
        source,
        options: options,
        contract: SsaExecutableContract(
          requiredBodies: {
            (library: File(source).absolute.uri.toString(), name: 'main'),
          },
        ),
      );
      // The loops contribute 1954913424. The shared log returns 1 then 12.
      await observe(
        program,
        '1954913437\n',
        foreign: true,
        args: ['24000000'],
        serial: serial,
      );
      await observe(
        program,
        '1954913437\n',
        foreign: true,
        args: ['24000000', 'ordered'],
        serial: true,
      );
    }
  });

  test(
    'independent calls in a native callback leave ownership on the caller',
    () async {
      const source = 'test/parallel/callback.dart';
      for (final (options, serial) in policies) {
        final program = await build(
          source,
          options: options,
          contract: SsaExecutableContract(
            requiredBodies: {
              for (final name in ['main', 'respond'])
                (library: File(source).absolute.uri.toString(), name: name),
            },
          ),
        );
        await observe(
          program,
          '1954913424\n',
          foreign: true,
          args: ['24000000'],
          serial: serial,
        );
      }
    },
  );

  test('a scalar pair joins or runs serially when starting fails', () async {
    const source = 'test/parallel/pair.dart';
    const output = '4722960623380085505\n';
    final serial = await build(source);
    expect(
      latin1.decode(File(serial).readAsBytesSync()),
      isNot(contains('pthread_create')),
    );
    await observe(serial, output, serial: true);

    final program = await compileWithFlag(source, '--parallel');
    for (final (flag, expected) in [('0', serial), ('auto', program)]) {
      final path = await compileWithFlag(source, '--parallel=$flag');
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
    const args = ['250000'];
    final program = await build(source, options: parallel);
    await observe(program, output, args: args, cpus: 1);
    await observe(program, output, args: args, cpus: 1, load: 1, serial: true);
    await observe(program, output, args: args, cpus: 3, joins: 3);
    await observe(program, output, args: args, cpus: 8, load: 15, joins: 4);
    if (Platform.isLinux) {
      // Three allowed CPUs on an eight-CPU host. The load is host-wide.
      await observe(
        program,
        output,
        args: args,
        cpus: 3,
        online: '0,3-5,8-11',
        load: 11,
        joins: 2,
      );
    }
    await observe(program, output, args: args, cpus: 8, lag: true);
    await observe(program, output, args: args, cpus: 3, failsAt: 3, joins: 2);
    await observe(program, output, args: args, cpus: 20, joins: 13);

    for (final (policy, busy, idle) in [
      ('2,none', 2, 2),
      ('2,auto', 2, 8),
      ('2,4', 2, 4),
    ]) {
      final path = await compileWithFlag(source, '--parallel=$policy');
      await observe(path, output, args: args, cpus: 1, load: 9, joins: busy);
      await observe(path, output, args: args, cpus: 8, joins: idle);
      await observe(path, output, args: args, cpus: 8, lag: true, joins: 2);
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
    for (final (options, serial) in policies) {
      final program = await build(
        'test/parallel/products.dart',
        options: options,
      );
      await observe(program, '2000002\n', serial: serial);
    }
  });

  for (final (name, output) in [
    (
      'serial',
      '1000003\n2000000\n12\n2000000\n2000012\n3\n2000000\n4000012\n5208364583375000\n500000500000\n',
    ),
    ('throws', '17\n'),
  ]) {
    test(
      'dependencies and observable effects keep their order in $name',
      () async {
        for (final (options, _) in policies) {
          final program = await build(
            'test/parallel/$name.dart',
            options: options,
          );
          await observe(program, output, serial: true);
        }
      },
    );
  }

  test('only scalar comparisons can join independent worker calls', () async {
    for (final (options, serial) in policies) {
      final program = await build('test/parallel/words.dart', options: options);
      await observe(program, '75\n0\n', serial: serial);
      await observe(program, '76\n12\n', args: ['effects'], serial: true);
    }
  });

  test('allocation and reference stores stay with the owner', () async {
    final program = await build(
      'test/collection/edges.dart',
      options: parallel,
    );
    await observe(program, '16809984\n', cpus: 8, serial: true);
  });

  test('a call with many operands joins its workers', () async {
    final input = File('${work.path}/wide.dart');
    final terms = [for (var i = 1; i <= 64; i++) 'mix(n, $i)'];
    await input.writeAsString('''
int mix(int n, int h) {
  if (n < 1) return h;
  return mix(n - 1, h * 31 + n);
}
int wide(int n) => ${terms.join(' + ')};
void main() {
  for (var i = 0; i < 1; i++) print(wide(250000 + i));
}
''');
    await observe(
      await build(input.resolveSymbolicLinksSync(), options: parallel),
      '6026643383569069600\n',
      joins: 2,
    );
  });

  test(
    'substring checks the range before lending the copy to workers',
    () async {
      for (final (options, serial) in policies) {
        final program = await build(
          'test/parallel/slices.dart',
          options: options,
        );
        await observe(program, 'true\n', serial: serial);
        await observe(program, '-1\n', args: ['past'], serial: true);
        if (!serial) await observe(program, 'true\n', fail: true);
      }
    },
  );

  for (final (kind, extension) in [
    (LibraryKind.object, 'o'),
    (LibraryKind.static, 'a'),
    (LibraryKind.shared, target == .macosArm64 ? 'dylib' : 'so'),
  ]) {
    test('only independent scalar calls start a worker in a C export '
        'from ${kind.name} output', () async {
      final source = File('test/parallel/roots.dart').absolute;
      final library = '${work.path}/roots.$extension';
      final (:bytes, :header, backend: _, fallback: _) = await buildLibrary(
        source.path,
        kind,
        await packagedSdk(target),
        name: library,
        options: parallel,
        ssaContract: SsaObjectContract(
          requiredBodies: {
            for (final name in [
              'walk',
              'root',
              'dependent',
              'independent',
              'chain',
              'alongside',
            ])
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
        if (kind == .shared) '-Wl,-rpath,${work.path}',
        '-pthread',
        '-o',
        caller,
      ]);
      expect(cc.exitCode, 0, reason: '${cc.stderr}');
      const output = '16 9 5850080104682465642\n';
      await observe(caller, output, joins: 2);
      // Either export runs serially when its worker cannot start.
      await observe(caller, output, failsAt: 1);
      await observe(caller, output, failsAt: 2);
    });
  }
}
