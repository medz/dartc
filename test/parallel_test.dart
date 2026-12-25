@Tags(['native'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/c.dart';
import 'support/compile.dart';
import 'support/observer.dart';
import 'support/parallel_outputs.dart';

void main() {
  setUpAll(setUpFixtures);
  late Directory work;
  late Observer observe;
  late String foreign;

  setUpAll(() async {
    work = Directory.systemTemp.createTempSync('dartc-parallel-');
    addTearDown(() => work.deleteSync(recursive: true));
    observe = await Observer.start(work.path);
    foreign = '${work.path}/foreign.${LibraryKind.shared.extension}';
    await compileSharedC('test/parallel/foreign.c', foreign);
  });

  Future<String> compileWithFlag(String source, String flag) async {
    final path = '${work.path}/$flag.exe';
    await commandKeeping(source, [flag], path);
    return path;
  }

  final policies = [
    for (final threads in [1, null, 2])
      (CompileOptions(target: target, threads: threads), threads == 1),
  ];
  final alone = CompileOptions(target: target, threads: 1);
  // Windows does not tell how much work waits for its processors.
  final hasLoad = target.system != .windows;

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
        final run = await runTestProgram(program, arguments: args);
        if (run == null) continue;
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
      // Each pair of turns after the first adds fold(0, 37) + fold(1, 53).
      await observe(
        program,
        '3634911744\n',
        args: ['24000000', 'tails', '1000000'],
        serial: serial,
      );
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

  test('threads share a loop only if no trip needs another one', () async {
    for (final (options, serial) in policies) {
      final program = await build('test/parallel/trips.dart', options: options);
      // Each loop passes enough bytes for one helper.
      for (final (name, n, output) in [
        ('other', 1200064, '(0, 0)'),
        ('same', 1200064, '0'),
        ('half', 2400064, '0'),
        ('next', 1200064, '0'),
        ('short', 1200064, '0'),
        ('total', 1200064, 'true'),
        ('marked', 600064, 'true'),
        ('doubles', 600064, '0'),
      ]) {
        await observe(
          program,
          '$output\n',
          args: [name, '$n'],
          serial: serial || name == 'next',
        );
      }
      // No list is long enough to pay for a thread.
      await observe(program, '0\n', args: ['same', '900000'], serial: true);
      if (!serial) {
        await observe(program, '0\n', args: ['half', '2400064'], fail: true);
      }
    }
  });

  test('independent sums share the work wherever they stand', () async {
    for (final (options, serial) in policies) {
      final program = await build(
        'test/parallel/contexts.dart',
        options: options,
      );
      for (final MapEntry(key: name, value: lines) in contextOutputs.entries) {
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
    for (final (options, serial) in policies) {
      final program = await build(
        'test/parallel/services.dart',
        options: options,
      );
      for (final MapEntry(key: service, value: output)
          in serviceOutputs.entries) {
        await observe(
          program,
          '$output\n',
          args: [service, '24000000'],
          serial: serial,
          environment: const {'DARTC_PACKAGE_CONFIG': 'packages.json'},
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
      await build('test/parallel/secure.dart'),
      'judged accepted 24000000 3 end [1954913424, 50049939]\n',
      args: [chain, key, '24000000'],
    );
  });

  test('scalar C calls stay ordered on the owner across a join', () async {
    const source = 'test/parallel/foreign.dart';
    for (final (options, serial) in policies) {
      final program = await build(source, options: options);
      // The loops contribute 1954913424. The shared log returns 1 then 12.
      await observe(
        program,
        '1954913437\n',
        args: ['24000000', foreign],
        serial: serial,
      );
      await observe(
        program,
        '1954913437\n',
        args: ['24000000', foreign, 'ordered'],
        serial: true,
      );
    }
  });

  test(
    'independent calls in a native callback leave ownership on the caller',
    () async {
      const source = 'test/parallel/callback.dart';
      for (final (options, serial) in policies) {
        final program = await build(source, options: options);
        await observe(
          program,
          '1954913424\n',
          args: ['24000000', foreign],
          serial: serial,
        );
      }
    },
  );

  test('isolates share one pool of helpers', () async {
    for (final (options, serial) in policies) {
      final program = await build(
        'test/parallel/isolates.dart',
        options: options,
      );
      const n = '24000000', sum = '1954913424';
      await observe(program, '$sum\n', args: [n], serial: serial);
      // One of them has the helpers, and the others work alone.
      final many = await runTestProgram(program, arguments: [n, 'many']);
      if (many != null) {
        expect((many.exitCode, many.stdout), (0, '{$sum}\n'));
      }
      // An isolate that has no stack left does not keep them.
      final after = await runTestProgram(program, arguments: [n, 'exhausted']);
      if (after != null) {
        expect((after.exitCode, after.stdout), (0, '$sum\n'));
      }
    }
  });

  test('a scalar pair joins or runs serially when starting fails', () async {
    const source = 'test/parallel/pair.dart';
    const output = '4722960623380085505\n';
    final serial = await build(source, options: alone);
    expect(
      latin1.decode(File(serial).readAsBytesSync()),
      isNot(
        contains(target.system == .windows ? 'CreateThread' : 'pthread_create'),
      ),
    );
    await observe(serial, output, serial: true);

    final flagged = await compileWithFlag(source, '--threads=1');
    expect(File(flagged).readAsBytesSync(), File(serial).readAsBytesSync());

    final program = await build(source);
    await observe(program, output, cpus: 6, joins: 6);
    await observe(program, output, fail: true);
    await observe(program, '2359680311630391303\n', args: ['one'], joins: 2);
    await observe(program, '686901\n', args: ['one', 'two'], serial: true);
    // All 160 batches share one resident worker until contention retires it.
    for (final load in ['0', if (hasLoad) '0,1,0']) {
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
    final program = await build(source);
    await observe(program, output, args: args, cpus: 1);
    await observe(program, output, args: args, cpus: 3, joins: 3);
    if (hasLoad) {
      await observe(
        program,
        output,
        args: args,
        cpus: 1,
        load: 1,
        serial: true,
      );
      await observe(program, output, args: args, cpus: 8, load: 15, joins: 4);
    }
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

    // Three threads are two helpers, if there are processors for them.
    final few = await compileWithFlag(source, '--threads=3');
    await observe(few, output, args: args, cpus: 1);
    await observe(few, output, args: args, cpus: 8, joins: 2);
    await observe(few, output, args: args, cpus: 8, lag: true);
    if (hasLoad) {
      await observe(few, output, args: args, cpus: 1, load: 9, serial: true);
    }
  });

  // The heap of a program for Windows has no room for the work of several.
  if (target.system != .windows) {
    test('threads mark a large heap together', () async {
      const source = 'test/parallel/live.dart', output = '21683996988\n';
      const several = '[12784737657, 12727652464, 12767923328, 12757193637]\n';
      final four = CompileOptions(target: target, threads: 4);
      final program = await build(source, options: four);
      await observe(program, output, cpus: 4, least: 6);
      await observe(program, output, cpus: 4, failsAt: 2, least: 4);
      // Threads that share one processor only wait for each other.
      await observe(program, output, cpus: 1, serial: true);
      await observe(
        await build(source, options: alone),
        output,
        cpus: 4,
        serial: true,
      );
      // Isolates that collect at the same time do not all get helpers.
      for (var i = 0; i < 5; i++) {
        final run = await runTestProgram(program, arguments: ['several']);
        if (run == null) continue;
        expect((run.exitCode, run.stdout), (0, several), reason: run.stderr);
      }
    });

    // Each of these objects leads to more than a thread keeps for others.
    test('threads mark objects with a thousand fields', () async {
      final directory = Directory.systemTemp.createTempSync('dartc-wide-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final source = File('${directory.path}/wide.dart')
        ..writeAsStringSync(_wide(1000));
      final four = CompileOptions(target: target, threads: 4);
      final program = await build(source.path, options: four);
      await observe(program, '479998800000\n', cpus: 4, least: 3);
    });
  }

  test('smaller batches reuse helpers and pressure retires them', () async {
    const source = 'test/parallel/batches.dart';
    const output = '-7041138326721916728\n';
    await observe(await build(source, options: alone), output, serial: true);
    final program = await build(source);
    await observe(program, output, cpus: 7, joins: 7);
    // Load 15 reduces the pool to three. The next large sum adds four.
    if (hasLoad) {
      await observe(program, output, cpus: 7, load: '0,15,0', joins: 11);
    }
  });

  test('each call owns its local fields and mutable frame storage', () async {
    const source = 'test/parallel/private.dart';
    const output = '1783104163300195777\n';
    await observe(await build(source, options: alone), output, serial: true);
    final program = await build(source);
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
    final program = await build('test/collection/edges.dart');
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
      await build(input.resolveSymbolicLinksSync()),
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

  test('a program that only moves bytes has no code for threads', () async {
    const source = 'test/parallel/moves.dart';
    final program = await build(source);
    await observe(program, '18 7\n', serial: true);
    expect(
      File(program).readAsBytesSync(),
      File(await build(source, options: alone)).readAsBytesSync(),
    );
  });

  for (final kind in LibraryKind.values) {
    test('only independent scalar calls start a worker in a C export '
        'from ${kind.name} output', () async {
      final linked = await buildForC(
        File('test/parallel/roots.dart').absolute.path,
        kind,
        directory: work.path,
        options: CompileOptions(target: target),
      );
      final caller = '${work.path}/caller.exe';
      await compileC([
        ...['-iquote', work.path, 'test/parallel/roots.c', linked],
        ...['-o', caller],
        if (kind == .shared && !Platform.isWindows) '-Wl,-rpath,${work.path}',
      ]);
      const output = '16 9 5850080104682465642 41199999\n';
      await observe(caller, output, joins: 3);
      // Each export runs serially when its worker cannot start.
      for (final i in [1, 2, 3]) {
        await observe(caller, output, joins: 2, failsAt: i);
      }
    });
  }
}

/// A program that checks all that objects with this many [fields] lead to.
String _wide(int fields) {
  String each(String Function(int) line) =>
      Iterable.generate(fields, line).join('\n');
  return '''
final class Leaf(final int id) {
  int check(Object? holds) => identical(holds, this) && next is Wide
      ? id
      : throw StateError('\$id');
  Object? next;
}

final class Wide(int from) {
  ${each((i) => 'Object? f$i;')}
  this {
    ${each((i) => 'f$i = Leaf(from + $i)..next = this;')}
  }
  int sum() {
    var sum = 0;
    ${each((i) => 'sum += (f$i as Leaf).check(f$i);')}
    return sum;
  }
}

void main() {
  var sum = 0;
  for (var round = 0; round < 6; round++) {
    final all = List.generate(400, (i) => Wide(i * $fields));
    for (final wide in all) {
      sum += wide.sum();
    }
  }
  print(sum);
}
''';
}
