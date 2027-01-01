/// The file that `--save-debugging-info` writes beside a program.
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

const _failing = r'''
int fail(List<int> list, int n) {
  if (n > 0) return fail(list, n - 1) + 1;
  throw StateError('$list');
}

// It calls itself, so it does not become a part of its caller.
int check(List<int> list, int n) {
  if (n > 100) return check(list, n - 1) + 1;
  if (n > 3) return fail(list, 1) + n;
  return list.length + n;
}

void show(List<int> list, int Function() run) {
  try {
    print(run());
  } catch (_, trace) {
    print(trace);
  }
}

void main(List<String> arguments) {
  final list = [1, 2, arguments.length];
  show(list, () => check(list, 1) + check(list, 4) + check(list, 5));
}
''';

/// Equal functions, blocks and starts of arms on several lines, functions that
/// only pass on what they get, and bodies with `async`.
const _merging = r'''
import 'dart:async';

int one(List<int> list, int n) {
  if (n > 9) return one(list, n - 1) + 1;
  return list.elementAt(n).compareTo(list.length);
}

int two(List<int> list, int n) {
  if (n > 9) return two(list, n - 1) + 1;

  return list.elementAt(n).compareTo(list.length);
}

int passed(List<int> list, int n) => one(list, n);

int arms(List<int> list, int n) {
  if (n.isEven) {
    print(list);
    return two(list, n);
  } else {
    print(list);
    return passed(list, n) * 3;
  }
}

class Sink {
  final List<int> list;
  Sink(this.list) {
    print(list);
    if (list.length > 9) print('many');
  }

  Future<void> close() async {
    await null;
    print(list);
  }

  Future<void> Function() get closing => close;
}

Future<void> main(List<String> arguments) async {
  final list = [1, 2, arguments.length];
  for (var i = 0; i < 3; i++) {
    print(arms(list, i));
  }
  final sink = Sink(list);
  await sink.closing();
  await sink.close();
  try {
    print(arms(list, 7));
  } catch (error, trace) {
    print('$error ${'$trace'.isEmpty}');
  }
}
''';

void main() {
  late Directory work;
  setUp(
    () => work = Directory(
      Directory.systemTemp
          .createTempSync('dartc-debugging-')
          .resolveSymbolicLinksSync(),
    ),
  );
  tearDown(() => work.deleteSync(recursive: true));
  String source(String text) =>
      (File('${work.path}/main.dart')..writeAsStringSync(text)).path;

  test('the code is the same whether its lines are noted or not', () async {
    final main = source(_merging);
    final (plain, noted) = await (
      build(main),
      build(main, linesRoot: '${work.uri}'),
    ).wait;
    expect(
      File(noted).readAsBytesSync(),
      orderedEquals(File(plain).readAsBytesSync()),
    );
  });

  test('a program that never fails has a file too', () async {
    final file = File('${work.path}/lines');
    await buildTo('${work.path}/program.exe', source('void main() {}'), [
      '--save-debugging-info=${file.path}',
    ]);
    expect(file.readAsBytesSync().take(4), [0x7f, ...'ELF'.codeUnits]);
  });

  test('tools read the lines of a trace from the file', () async {
    final file = '${work.path}/lines', program = '${work.path}/program.exe';
    await buildTo(program, source(_failing), ['-S', file]);
    final run = await runTestProgram(program);
    if (run == null) return;
    final trace = RegExp(
      r'^#\d+ (.*) \((0x[0-9a-f]+)\)$',
      multiLine: true,
    ).allMatches(run.stdout).toList();
    expect(
      [for (final line in trace) line[1]],
      ['fail', 'fail', 'check', 'main.<anonymous closure>', 'main'],
    );
    final read = await Process.run('addr2line', [
      '-ipfe',
      file,
      for (final line in trace) line[2]!,
    ]);
    expect((read.stdout as String).trim().split('\n'), [
      'fail at ./main.dart:3',
      'fail at ./main.dart:2',
      'check at ./main.dart:9',
      'main.<anonymous closure> at ./main.dart:23',
      'show at ./main.dart:15',
      ' (inlined by) main at ./main.dart:23',
    ], reason: '${run.stdout}${read.stderr}');
  }, testOn: 'linux');
}
