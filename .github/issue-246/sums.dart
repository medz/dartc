import 'dart:io';

import 'applications.dart' as apps;
import 'matrix.dart' as matrix;
import 'native.dart';
import 'observe.dart';
import 'recheck.dart' show inspect;
import 'seven.dart' as seven;

const flags = ['--only-ssa', '--report-backend'];
const header = '-Ibench/native/heap_calls';
final root = results.path;
const path = 'test/library/sums.dart';

String variant(String dir, bool grow, int count, bool hot) {
  final file = grow ? path : 'bench/programs/lists.dart';
  if (!hot && count == 1) return file;
  var source = File(file).readAsStringSync();
  if (grow) {
    File('test/library/steps.dart').copySync('$dir/steps.dart');
    if (count > 1) {
      source = source
          .replaceFirst(
            '  for (var n',
            '  for (var r=0; r<$count; ++r){\n  for (var n',
          )
          .replaceFirst('  print(total);', '  }\n  print(total);');
    }
  } else {
    source = source.replaceFirst(
      'repeat(2000, 1000)',
      'repeat(${count * 2000}, 1000)',
    );
  }
  if (hot) {
    source = source.replaceFirst('void main() {', 'void main() {\n  print(1);');
  }
  return (File('$dir/program.dart')..writeAsStringSync(source)).path;
}

void record(String id, String arm, String path) {
  note({
    'nodes': id,
    'arm': arm,
    ...image(path),
    if (arm != 'dartc')
      'listing': tool(mac ? ['otool', '-tvV', path] : ['objdump', '-d', path]),
  });
}

void time(
  String id,
  Arms arms,
  String expected,
  int work,
  bool hot,
  bool timed, {
  List<String> options = flags,
}) {
  verify(arms, [], expected);
  for (final file in [arms.dartc, arms.c, arms.assembly]) {
    final run = observe([file], timer: timerFor(hot));
    check(run.code == 0 && run.out == expected && run.err.isEmpty, [file, run]);
    note({
      'warmup': id,
      'file': file,
      'code': run.code,
      'stdout': run.out,
      ...run.cost,
    });
  }
  print('$id checked');
  if (timed) compare(id, arms, [], expected, options, work, hot);
}

void executable(bool grow, int count, bool hot, bool timed, bool range) {
  final id =
      '${grow ? "sums" : "lists"}-${count == 1 ? "input" : "long"}-${hot ? "hot" : "whole"}';
  final dir = (Directory('$root/$id')..createSync(recursive: true)).path;
  final source = variant(dir, grow, count, hot);
  final binary = '$dir/strict';
  command([
    'build/dartc',
    source,
    '--report-backend',
    '-o',
    '$dir/default',
  ], backend: 'ssa');
  command(['build/dartc', source, ...flags, '-o', binary], backend: 'ssa');
  check(hash('$dir/default') == hash(binary), source);
  note({
    'source': source,
    'digest': hash(source),
    'default': hash('$dir/default'),
  });
  record(id, 'dartc', binary);
  inspect(source, binary);
  final caller = '$dir/caller.o';
  command([
    clang,
    ...optimization,
    header,
    '-Wall',
    '-Werror',
    '-DVARY=${grow ? 1 : 0}',
    '-DROUNDS=$count',
    if (hot) '-DMARK',
    '-c',
    '$controls/nodes_caller.c',
    '-o',
    caller,
  ]);
  String link(String arm) {
    final file = '$dir/$arm';
    final src = arm == 'c' ? 'nodes.c' : 'nodes.$arch.S';
    command([
      clang,
      ...optimization,
      '-Wall',
      '-Werror',
      if (range) '-DPREFLIGHT',
      caller,
      '$controls/$src',
      '-o',
      file,
    ]);
    record(id, arm, file);
    command([file, 'bounds']);
    return file;
  }

  final arms = (dartc: binary, c: link('c'), assembly: link('assembly'));
  final value = grow ? 1999 * 2000 * 2001 ~/ 6 : 2000 * 1000 * 1001 ~/ 2;
  final output = '${hot ? "1\n" : ""}${count * value}\n';
  time(id, arms, output, 2000 * count, hot, timed);
}

void loader(bool timed) {
  command([
    clang,
    ...optimization,
    '-fPIC',
    '-c',
    '$controls/gate.c',
    '-o',
    '$root/gate.o',
  ]);
  for (final strict in [false, true]) {
    matrix.id = 'mir-${strict ? "strict" : "default"}/steps/shared';
    matrix.library('steps', 'shared', [if (strict) '--only-ssa']);
  }
  final images = {
    'dartc': '${matrix.work}/steps.${seven.extension("shared")}',
    for (final arm in ['c', 'assembly'])
      arm: seven.reference('shared', arm, matrix.work),
  };
  for (final entry in images.entries) {
    seven.describe('shared', entry.key, entry.value);
  }
  final caller = '$root/load.o';
  command([
    clang,
    ...optimization,
    '-Wall',
    '-Werror',
    '-Dmain=load_three',
    '-c',
    'test/library/loader.c',
    '-o',
    caller,
  ]);
  for (final hot in [false, true]) {
    final id = 'load-three-${hot ? "hot" : "whole"}';
    final dir = (Directory('$root/$id')..createSync()).path;
    String link(String arm) {
      final file = '$dir/$arm';
      command([
        clang,
        ...optimization,
        header,
        '-Wall',
        '-Werror',
        if (hot) '-DMARK',
        '-DIMAGE="${images[arm]}"',
        '$controls/open.c',
        caller,
        if (!mac) '-ldl',
        '-o',
        file,
      ]);
      note({
        'loads': id,
        'arm': arm,
        'library': images[arm]!,
        'caller': hash(caller),
        ...image(file),
      });
      return file;
    }

    final arms = (
      dartc: link('dartc'),
      c: link('c'),
      assembly: link('assembly'),
    );
    final output = hot ? '1\n5 1333333000\n0\n' : '5 1333333000\n';
    time(
      id,
      arms,
      output,
      3,
      hot,
      timed,
      options: [...flags, '--kind', 'shared'],
    );
  }
}

Future<void> main(List<String> args) async {
  if (args.contains('sdk')) {
    apps.measure((name: 'sums', entry: File(path).absolute, args: <String>[]));
    return;
  }
  final timed = !args.contains('check');
  final range = args.contains('range');
  prepare();
  try {
    for (final grow in [true, false]) {
      for (final count in [1, grow ? 16 : 20]) {
        for (final hot in [false, true]) {
          executable(grow, count, hot, timed, range);
        }
      }
    }
    if (!range) loader(timed);
  } finally {
    if (!range) await matrix.raw.close();
  }
}
