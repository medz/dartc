import 'dart:io';
import 'dart:math' show max;

import '../../bench/answers.dart';
import '../../bench/compare.dart' hide main;
import 'native.dart';
import 'observe.dart';

final scratch = Directory('build/policies').absolute..createSync();
const policies = ['0', 'auto', '1,none'];
const independent = ['24000000', '24000001'];
const dependent = ['24000000', 'then', '24000001'];
const serialResult =
    '1000003\n2000000\n12\n2000000\n2000012\n2000002\n3\n2000000\n4000012\n5208364583375000\n500000500000\n';
final probes = {
  mac ? 'DYLD_INSERT_LIBRARIES' : 'LD_PRELOAD': File('build/observe')
      .absolute
      .path,
};
final paths = <String, Map<String, String>>{};

String compile(String name, String policy, String source) {
  final path = '${scratch.path}/$name-$policy';
  final flags = ['--parallel=$policy', '--report-backend'];
  command([
    'build/dartc',
    source,
    ...flags,
    '-o',
    '$path-default',
  ], backend: 'ssa');
  command([
    'build/dartc',
    source,
    ...flags,
    '--only-ssa',
    '-o',
    path,
  ], backend: 'ssa');
  check(hash(path) == hash('$path-default'), path);
  note({
    'program': name,
    'policy': policy,
    'default': hash('$path-default'),
    ...image(path),
  });
  if (policy == '0') {
    command([
      'build/dartc',
      source,
      '--report-backend',
      '-o',
      '$path-unset',
    ], backend: 'ssa');
    check(hash('$path-unset') == hash(path), path);
  }
  return path;
}

void probe(
  String name,
  String policy,
  List<String> args,
  String expected,
  bool eligible, {
  bool fail = false,
  bool sampled = false,
}) {
  final path = paths[name]![policy]!;
  final env = {
    ...probes,
    if (!sampled) 'TEST_CPUS': '2',
    if (fail) 'FAIL_CREATE': '1',
  };
  final r = observe([path, ...args], env: env);
  final joins = RegExp(
    r'^joined (\d+) (\d+) (\d+)$',
    multiLine: true,
  ).allMatches(r.err);
  int overlap = 0;
  for (final match in joins) {
    final excess =
        int.parse(match[1]!) + int.parse(match[2]!) - int.parse(match[3]!);
    overlap = max(overlap, excess);
  }
  note({
    'probe': name,
    'policy': policy,
    'args': args,
    'env': env,
    'exit': r.code,
    'stdout': r.out,
    'stderr': r.err,
    'joins': joins.length,
    'lowerBoundNs': overlap,
  });
  check(r.code == 0 && r.out == expected, r);
  if (fail) check(r.err.contains('create failed'), r);
  if (!eligible || policy == '0' || fail) {
    check(joins.isEmpty, r);
  } else if (!sampled || policy == '1,none') {
    check(joins.isNotEmpty, r);
  }
}

void observations() {
  for (final policy in policies) {
    for (final actual in [false, true]) {
      probe(
        'loops',
        policy,
        independent,
        '1954913424\n',
        true,
        sampled: actual,
      );
      probe('loops', policy, dependent, '1910840427\n', false, sampled: actual);
      probe(
        'foreign',
        policy,
        ['24000000'],
        '1954913437\n',
        true,
        sampled: actual,
      );
      probe(
        'foreign',
        policy,
        ['24000000', 'ordered'],
        '1954913437\n',
        false,
        sampled: actual,
      );
    }
    if (policy != '0') {
      probe('loops', policy, independent, '1954913424\n', true, fail: true);
    }
    probe('loops', policy, ['-1', '0'], '90\n', false);
    probe('serial', policy, [], serialResult, false);
    probe('throws', policy, [], '17\n', false);
    probe('throws', policy, ['x'], '7\n', false);
    probe('pair', policy, ['a', 'b'], '686901\n', false);
    probe('pair', policy, [], '4722960623380085505\n', true);
    for (final n in [100000, 200000, 250000, 500000]) {
      final args = List.filled(2 + n ~/ 25000, 'x');
      probe('pair', policy, args, pair(n), n >= 250000);
    }
  }
  for (final name in ['serial', 'throws']) {
    check(paths[name]!.values.map(hash).toSet().length == 1, name);
  }
}

String pair(int n) {
  BigInt squares(BigInt x) =>
      x * (x + BigInt.one) * (BigInt.two * x + BigInt.one) ~/ BigInt.from(6);
  final a = BigInt.from(n);
  final both = squares(a) + squares(a + BigInt.one);
  return '${(BigInt.from(160) * both).toSigned(64)}\n';
}

void schedule() {
  void test(
    String name,
    String input,
    List<String> args,
    String expected,
    int work, {
    int runs = 11,
  }) {
    final binaries = paths[name]!;
    for (final policy in policies.skip(1)) {
      compareExecutables(
        '$name-$input-$policy',
        binaries['0']!,
        binaries[policy]!,
        args,
        ExpectedOutput(expected),
        scratch,
        runs: runs,
        work: work,
        nativeTimer: timerFor(false),
      );
    }
  }

  test('pair', 'tiny', ['a', 'b'], '686901\n', 1);
  test('pair', 'unequal', ['x'], '2359680311630391303\n', 1);
  test('pair', 'large', [], '4722960623380085505\n', 1);
  for (final n in [100000, 200000, 250000, 300000, 500000]) {
    final args = List.filled(2 + n ~/ 25000, 'x');
    test('pair', '$n', args, pair(n), 160, runs: 33);
  }
  test('loops', 'two', independent, '1954913424\n', 48000001);
  test('loops', 'chain', dependent, '1910840427\n', 48000001);
  test('serial', 'effects', [], serialResult, 1);
  test('throws', 'error', [], '17\n', 1);
  test('throws', 'valid', ['x'], '7\n', 1);
}

void references(bool hot, bool timed) {
  final interval = hot ? 'hot' : 'whole';
  final source = File('test/parallel/loops.dart');
  final modified = File('${results.path}/loops-hot.dart');
  if (hot) {
    modified.writeAsStringSync(
      source.readAsStringSync().replaceFirst(
        '  if (args.length',
        '  print(1);\n  if (args.length',
      ),
    );
  }
  for (final policy in policies) {
    final path = hot
        ? compile('loops-hot', policy, modified.path)
        : paths['loops']![policy]!;
    final folder = Directory('${results.path}/$interval-$policy')..createSync();
    final kernel = 'bench/native/history/sum';
    String control(String suffix) {
      final binary = '${folder.path}/$suffix';
      command([
        clang,
        ...optimization,
        '-pthread',
        '-Ibench/native/heap_calls',
        if (hot) '-DHOT',
        '-DHELPER=${policy == '0' ? 0 : 1}',
        '$controls/loops.c',
        '$kernel.$suffix',
        '-o',
        binary,
      ]);
      note({
        'control': binary,
        ...image(binary),
        'symbols': tool(['nm', binary]),
        'listing': tool(
          mac ? ['otool', '-tvV', binary] : ['objdump', '-d', binary],
        ),
      });
      return binary;
    }

    final arms = (
      dartc: path,
      c: control('kernel.c'),
      assembly: control('$arch.S'),
    );
    for (final (name, args, result) in [
      ('two', independent, '1954913424'),
      ('chain', dependent, '1910840427'),
    ]) {
      final expected = '${hot ? "1\n" : ""}$result\n';
      verify(arms, args, expected);
      if (timed) {
        compare(
          'loops-$name-$policy-$interval',
          arms,
          args,
          expected,
          ['--parallel=$policy', '--only-ssa', '--report-backend'],
          48000001,
          hot,
        );
      }
    }
  }
}

void main(List<String> args) {
  prepare();
  final timed = !args.contains('check');
  for (final name in ['loops', 'pair', 'foreign', 'serial', 'throws']) {
    print('Checking $name');
    paths[name] = {
      for (final policy in policies)
        policy: compile(name, policy, 'test/parallel/$name.dart'),
    };
  }
  observations();
  if (timed) schedule();
  references(false, timed);
  references(true, timed);
}
