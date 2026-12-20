import 'dart:io';

import '../../bench/answers.dart';
import '../../bench/compare.dart' hide main;
import '../../bench/programs.dart';
import 'native.dart';
import 'observe.dart';

const history = 'bench/native/history';
const flags = ['--only-ssa', '--report-backend'];
const length = 16000003;
const mask = 0x7fffffff;
final coefficients = affine();
final factor = coefficients.$1;
final bias = coefficients.$2;

// Compose the known fixed block by independent coefficient updates.
// Check both coefficients against the repository's doubled prefixes.
(int, int) affine() {
  var a = 1, b = 0;
  for (var i = 0; i < 4000000; i++) {
    a = (31 * a) & mask;
    b = (31 * b + i) & mask;
  }
  for (final seed in [0, 1, 37, -41]) {
    check(
      (a * seed + b) & mask ==
          int.parse(benchAnswer('sum', ['$seed']).value.trim()),
      seed,
    );
  }
  return (a, b);
}

int composed(int seed, int count) {
  var a = factor, b = bias;
  while (count > 0) {
    if (count.isOdd) seed = (a * seed + b) & mask;
    b = ((a + 1) * b) & mask;
    a = (a * a) & mask;
    count >>= 1;
  }
  return seed;
}

bool sum(String name) => name == 'sum' || name == 'record_sum';

String dartHot(String name, String input) {
  if (sum(name)) {
    const direct = '(a,b) => a+b';
    const record = r'(a,b) { final p=(a,b); return p.$1+p.$2; }';
    final body = File('bench/programs/sum.dart').readAsStringSync();
    final loop = body.substring(
      body.indexOf('  for ('),
      body.indexOf('  print(value);'),
    );
    return '''
int fold(int value,int Function(int,int) add) {
$loop
  return value;
}
void main(List<String> args) {
  var value=int.parse(args.first);
  final count=int.parse(args.last);
  print(1);
  for(var i=0;i<count;i++) {
    value=fold(value,${name == 'sum' ? direct : record});
  }
  print(value);
}
''';
  }
  var body = input.replaceFirst('void main() {', 'void main() {\n  print(1);');
  if (name == 'sieve') {
    body = body
        .replaceFirst(
          '  for (var i = 0; i < 4;',
          '  var result=0;\n  for (var i = 0; i < 4;',
        )
        .replaceFirst(
          'print(listSieve(4000000));',
          'result+=listSieve(4000000);',
        )
        .replaceFirst(
          'print(byteSieve(4000000));',
          'result+=byteSieve(4000000);',
        );
    body = body.replaceRange(
      body.lastIndexOf('}'),
      body.length,
      '  print(result);\n}\n',
    );
  }
  if (name == 'trees') {
    body = body
        .replaceFirst('const most = 16;', 'var result=0;\n  const most = 16;')
        .replaceFirst(r"print('$depth $sum');", 'result+=sum;')
        .replaceFirst('print(count(kept));', 'print(result+count(kept));');
  }
  return body;
}

String callerHot(String name, String input) {
  final marked = input.replaceFirst(
    'int main(void) {',
    'int main(void) {\n  write_integer(1);',
  );
  final body = '#include "hot.h"\n$marked';
  return switch (name) {
    'lists' => body.replaceFirst(
      r'printf("%lld\n", (long long)sum_lists(storage, 1000, 2000));',
      'write_integer(sum_lists(storage,1000,2000));',
    ),
    'kept' => body.replaceFirst(
      r'printf("%llu\n", (unsigned long long)result);',
      'write_integer(result);',
    ),
    'trees' =>
      body
          .replaceFirst('Tree *arena =', 'int64_t result = 0;\n  Tree *arena =')
          .replaceFirst(
            r'printf("%d %lld\n", d, (long long)sum);',
            'result+=sum;',
          )
          .replaceFirst(
            r'printf("%lld\n", (long long)count(kept));',
            'write_integer(result+count(kept));',
          ),
    'sieve' =>
      body
          .replaceFirst(
            'Bytes *a = malloc',
            'int64_t result = 0;\n  Bytes *a = malloc',
          )
          .replaceAllMapped(
            RegExp(
              r'printf\("%lld\\n", \(long long\)(run\(a, LIMIT, [12]\))\);',
            ),
            (m) => 'result+=${m[1]};',
          )
          .replaceFirst('free(a);', 'write_integer(result);\n  free(a);'),
    _ => throw StateError(name),
  };
}

String answer(String name, List<String> args, bool hot) {
  if (hot && sum(name)) {
    return '1\n${composed(int.parse(args.first), int.parse(args.last))}\n';
  }
  final expected = benchAnswer(name, args).value;
  if (!hot) return expected;
  final value = expected
      .trim()
      .split('\n')
      .map((s) => int.parse(s.split(' ').last))
      .reduce((x, y) => x + y);
  return '1\n$value\n';
}

typedef Sources = ({
  String caller,
  String kernel,
  String asm,
  List<String> flags,
});
Sources sources(String name, Directory dir, bool hot) {
  if (sum(name)) {
    return (
      caller: hot ? '$controls/repeat.c' : '$history/sum.caller.c',
      kernel: '$history/sum.kernel.c',
      asm: '$history/sum.$arch.S',
      flags: [
        '-DREPEATS=1',
        if (name == 'record_sum') '-DRECORD',
        '-DFIXED_FACTOR=$factor',
        '-DFIXED_BIAS=$bias',
      ],
    );
  }
  final extract = referenceSources('bench/lists.md', dir);
  final prefix = name == 'kept' ? 'bench/native/heap/' : '$history/$name.';
  final caller = name == 'lists' ? extract('caller.c') : '${prefix}caller.c';
  var text = File(caller).readAsStringSync();
  if (name == 'lists') text = text.replaceFirst('1000, 40000', '1000, 2000');
  if (hot) text = callerHot(name, text);
  final file = File('${dir.path}/caller.c')..writeAsStringSync(text);
  return (
    caller: file.path,
    kernel: name == 'lists' ? extract('kernel.c') : '${prefix}kernel.c',
    asm: name == 'lists' ? extract('$arch.S') : '$prefix$arch.S',
    flags: [
      if (name == 'kept') '-Ibench/native/heap',
      if (name == 'trees') ...['-I$history', '-DEXTRA=4'],
      if (name == 'sieve') ...['-DROUNDS=4', '-DPAIRS', '-DMASKS'],
    ],
  );
}

Arms build(String name, String source, Directory dir, bool hot) {
  final files = sources(name, dir, hot);
  final binary = '${dir.path}/strict';
  for (final strict in [false, true]) {
    final path = strict ? binary : '${dir.path}/default';
    command([
      'build/dartc',
      source,
      if (strict) '--only-ssa',
      '--report-backend',
      '-o',
      path,
    ], backend: 'ssa');
    note({'dartc': source, 'sourceSha256': hash(source), ...image(path)});
  }
  check(hash(binary) == hash('${dir.path}/default'), source);
  String control(String label, String kernel) {
    final path = '${dir.path}/$label';
    command([
      clang,
      ...optimization,
      '-Ibench/native/heap_calls',
      ...files.flags,
      files.caller,
      kernel,
      '-o',
      path,
    ]);
    note({
      'control': label,
      'kernel': kernel,
      'kernelSha256': hash(kernel),
      'caller': files.caller,
      'callerSha256': hash(files.caller),
      ...image(path),
      'listing': tool(mac ? ['otool', '-tvV', path] : ['objdump', '-d', path]),
    });
    return path;
  }

  return (
    dartc: binary,
    c: control('c', files.kernel),
    assembly: control('assembly', files.asm),
  );
}

void measure(String name, Uri uri, List<String> input, bool hot, bool timed) {
  final id = '$name-${hot ? "hot" : "whole"}';
  final dir = Directory('${results.path}/$id')..createSync();
  var source = File.fromUri(uri);
  if (hot) {
    final text = dartHot(name, source.readAsStringSync());
    source = File('${dir.path}/program.dart')..writeAsStringSync(text);
  }
  final arms = build(name, source.path, dir, hot);
  if (sum(name)) {
    for (final seed in ['37', '-41', '2147483648']) {
      final args = [seed, if (hot) '17'];
      verify(arms, args, answer(name, args, hot));
    }
  }
  final args = sum(name) && hot ? ['-41', '$length'] : input;
  final expected = answer(name, args, hot);
  verify(arms, args, expected);
  for (final path in [arms.c, arms.dartc, arms.assembly]) {
    final r = observe([path, ...args], timer: timerFor(hot));
    check(r.code == 0 && r.out == expected, [path, r]);
    note({
      'warmup': id,
      'file': path,
      'args': args,
      'stdout': r.out,
      'code': r.code,
      ...r.cost,
    });
  }
  if (timed) {
    compare(
      id,
      arms,
      args,
      expected,
      flags,
      hot && sum(name) ? length : 1,
      hot,
    );
  }
}

void main(List<String> args) {
  prepare();
  final failures = <String>[];
  for (final p in benchPrograms(Directory('bench/programs').absolute.uri)) {
    for (final hot in [false, true]) {
      print('${p.name} hot=$hot');
      try {
        measure(p.name, p.uri, p.arguments, hot, !args.contains('check'));
      } catch (error, stack) {
        failures.add('${p.name} hot=$hot');
        stderr.writeln('$error\n$stack');
      }
    }
  }
  check(failures.isEmpty, failures);
}
