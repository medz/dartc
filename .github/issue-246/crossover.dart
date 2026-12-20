import 'dart:io';

import '../../bench/answers.dart';
import '../../bench/compare.dart' hide main;
import 'native.dart';
import 'observe.dart';
import 'parallel.dart' show compile, pair, policies, probes, scratch;
import 'sections.dart';

const inputs = [100000, 200000, 250000, 300000];
List<String> arguments(int n) => List.filled(2 + n ~/ 25000, 'x');

String expected(int n, bool hot) {
  final result = int.parse(pair(n).trim());
  // The hot control repeats exactly ten blocks of 160 pairs.
  return hot ? '1\n${10 * result}\n' : '$result\n';
}

String generate(String source, String policy, bool hot) {
  final file = compile(hot ? 'extended' : 'pair', policy, source);
  final named = '$file-symbols';
  command([
    'build/dartc',
    source,
    '--parallel=$policy',
    '--only-ssa',
    '--report-backend',
    '--symbols',
    '-o',
    named,
  ], backend: 'ssa');
  final a = codeSection(file), b = codeSection(named);
  check(
    a.length == b.length && !a.asMap().entries.any((e) => e.value != b[e.key]),
    file,
  );
  final symbols = tool(['nm', '-n', named]);
  note({
    'name': file,
    'policy': policy,
    'hot': hot,
    'symbols': symbols,
    'listing': tool(mac ? ['otool', '-tvV', named] : ['objdump', '-d', named]),
  });
  if (policy == '0') check(!symbols.contains('pthread_create'), file);
  File(file).copySync('${results.path}/pair-$policy-$hot');
  return file;
}

Arms alternatives(String app, String policy, bool hot) {
  final path = '${results.path}/$policy-$hot';
  String control(String suffix, String source) {
    final binary = '$path-$suffix';
    command([
      clang,
      ...optimization,
      '-pthread',
      '-Ibench/native/heap_calls',
      '-DHELPER=${policy == '0' ? 0 : 1}',
      '-DTIMES=${hot ? 1600 : 160}',
      if (hot) '-DHOT',
      '$controls/pair.c',
      '$controls/squares.$source',
      '-o',
      binary,
    ]);
    note({
      'control': binary,
      ...image(binary),
      'listing': tool(
        mac ? ['otool', '-tvV', binary] : ['objdump', '-d', binary],
      ),
    });
    return binary;
  }

  return (
    dartc: app,
    c: control('c', 'c'),
    assembly: control('assembly', '$arch.S'),
  );
}

void observeBudget(String policy, Arms arms, int n, bool hot) {
  for (final app in [arms.dartc, arms.c, arms.assembly]) {
    final r = observe([app, ...arguments(n)], env: probes);
    final joins = RegExp('joined ').allMatches(r.err).length;
    note({
      'observed': app,
      'policy': policy,
      'n': n,
      'hot': hot,
      'joins': joins,
      'stdout': r.out,
      'stderr': r.err,
      'exit': r.code,
    });
    check(r.code == 0 && r.out == expected(n, hot), r);
    if (policy == '0' || n < 250000) check(joins == 0, r);
    if (policy == '1,none' && n >= 250000) check(joins == 1, r);
  }
}

void examine(bool hot, bool timed) {
  final original = File('test/parallel/pair.dart');
  final long = File('${results.path}/extended.dart');
  if (hot) {
    final code = original
        .readAsStringSync()
        .replaceFirst('  final count =', '  print(1);\n  final count =')
        .replaceFirst('repeat(160,', 'repeat(1600,');
    long.writeAsStringSync(code);
  }
  final source = hot ? long.path : original.path;
  final arms = {
    for (final p in policies) p: alternatives(generate(source, p, hot), p, hot),
  };
  for (final n in inputs) {
    final args = arguments(n);
    final answer = expected(n, hot);
    for (final policy in policies) {
      final selected = arms[policy]!;
      final id = 'pair-$n-$policy-${hot ? "1600-hot" : "160-whole"}';
      print(id);
      observeBudget(policy, selected, n, hot);
      verify(selected, args, answer);
      if (!timed) continue;
      if (policy != '0') {
        compareExecutables(
          id,
          arms['0']!.dartc,
          selected.dartc,
          args,
          ExpectedOutput(answer),
          scratch,
          runs: hot ? 11 : 33,
          work: hot ? 1600 : 160,
          nativeTimer: timerFor(hot),
        );
      }
      if (hot) {
        shortRun(id, selected, args, answer, true, work: 1600);
      } else {
        compare(
          id,
          selected,
          args,
          answer,
          ['--parallel=$policy', '--only-ssa', '--report-backend'],
          160,
          false,
        );
      }
    }
  }
}

void main(List<String> args) {
  prepare();
  for (final hot in [false, true]) {
    examine(hot, !args.contains('check'));
  }
}
