import 'dart:convert';
import 'dart:io';

import '../../bench/compare.dart' hide main;
import 'observe.dart';

const revision = '1d1636be8a3974c3c3e2e1fe6df58bbb53bd1197';
const controls = 'build/control';
const optimization = ['-O2', '-g0', '-fwrapv'];
final arch = host.split('-').last;
final manifest = File('${results.path}/native.jsonl');
final clang = tool(['which', 'clang']).trim();

void note(Map<String, Object> row) {
  manifest.writeAsStringSync('${jsonEncode(row)}\n', mode: FileMode.append);
}

void command(List<String> args, {String? backend}) {
  final r = observe(args);
  note({
    'command': args,
    'exit': r.code,
    'stdout': r.out,
    'stderr': r.err,
    ...r.cost,
  });
  check(r.code == 0, [args, r]);
  if (backend != null) {
    check(r.out.startsWith('backend=$backend target=$host\n'), [args, r]);
  }
}

void prepare() {
  requireCommittedSources(Directory.current.path);
  final hot = File('build/hot').absolute.path;
  const base = 'bench/native/heap_calls';
  command([
    clang,
    ...optimization,
    if (mac) '-dynamiclib' else ...['-shared', '-fPIC'],
    '$base/hot.c',
    if (!mac) '-ldl',
    '-o',
    hot,
  ]);
  command([
    clang,
    ...optimization,
    '-DHOT',
    '-DHOT_PROBE="$hot"',
    '$base/clock.c',
    '-o',
    'build/hot-clock',
  ]);
}

typedef Arms = ({String dartc, String c, String assembly});
String timerFor(bool hot) =>
    File(hot ? 'build/hot-clock' : 'build/clock').absolute.path;

void verify(Arms arms, List<String> arguments, String expected) {
  for (final path in [arms.dartc, arms.c, arms.assembly]) {
    final r = observe([path, ...arguments]);
    note({
      'execute': path,
      'args': arguments,
      'code': r.code,
      'stdout': r.out,
      'stderr': r.err,
    });
    check(r.code == 0 && r.out == expected && r.err.isEmpty, [
      path,
      arguments,
      r,
    ]);
  }
}

/// One call can take less time than the timer resolution. Observe it in
/// an 11-round rotation and repeat the work at scale in the same image.
void shortRun(
  String name,
  Arms arms,
  List<String> args,
  String expected,
  bool hot, {
  int work = 1,
  int rounds = 11,
}) {
  final control = File(arms.c).copySync('${arms.c}-control').path;
  final paths = [arms.c, arms.dartc, arms.assembly, control];
  for (var i = -1; i < rounds; i++) {
    for (final j in benchOrder(i < 0 ? 0 : i, 4)) {
      final r = observe([paths[j], ...args], timer: timerFor(hot));
      check(r.code == 0 && r.out == expected, [paths[j], r]);
      recordMeasurement('short', name, {
        'round': i,
        'arm': ['c', 'dartc', 'assembly', 'control'][j],
        'args': args,
        'work': work,
        'exit': r.code,
        'stdout': r.out,
        ...r.cost,
      });
    }
  }
}

void compare(
  String name,
  Arms arms,
  List<String> args,
  String expected,
  List<String> flags,
  int work,
  bool hot,
) {
  final oracle = File('${results.path}/$name.out')..writeAsStringSync(expected);
  final path = File(arms.dartc)
      .copySync('${File(arms.dartc).parent.path}/$name')
      .path;
  note({
    'case': name,
    'work': work,
    'args': args,
    'expected': expected,
    'options': flags,
    'timer': timerFor(hot),
    'c': arms.c,
    'dartc': path,
    'assembly': arms.assembly,
  });
  compareReferences(
    revision,
    path,
    arms.c,
    arms.assembly,
    oracle.path,
    options: flags,
    arguments: args,
    nativeTimer: timerFor(hot),
    work: work,
  );
}
