/// What a stack trace tells of the bodies that wait for an `async` one.
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('dartc-trace-'));
  tearDown(() => work.deleteSync(recursive: true));

  String source(String text) =>
      (File('${work.path}/main.dart')..writeAsStringSync(text)).path;

  test('a stack trace goes on to the bodies that wait', () async {
    final main = source('''
Future<void> deep() async {
  await null;
  print(StackTrace.current);
}

Future<void> middle() async {
  await deep();
}

Stream<int> numbers() async* {
  await null;
  print(StackTrace.current);
  yield 1;
}

Future<void> main() async {
  await middle();
  await Future.wait([middle()]);
  await for (final _ in numbers()) {}
}
''');
    final program = '${work.path}/waits';
    final built = await command(['build', main, '-o', program]);
    expect((built.code, built.errors), (0, ''));
    final run = await runTestProgram(program);
    if (run == null) return;
    String waiting(int line) =>
        '#0 deep (main.dart:3)\n'
        '<asynchronous suspension>\n'
        '#1 middle (main.dart:7)\n'
        '<asynchronous suspension>\n'
        '#2 main (main.dart:$line)\n'
        '<asynchronous suspension>\n'
        '\n';
    expect(
      run.stdout,
      '${waiting(17)}${waiting(18)}'
      '#0 numbers (main.dart:12)\n'
      '<asynchronous suspension>\n'
      '#1 main (main.dart:19)\n'
      '<asynchronous suspension>\n'
      '\n',
    );
  }, tags: 'native');

  test('a stack trace tells a circle of waits once', () async {
    final main = source('''
import 'dart:async';

late Future<void> first, second;
void main() {
  final bridge = Completer<void>();
  Future<void> running() async {
    await null;
    print(StackTrace.current);
  }

  Future<void> one() async => await Future.wait([running(), bridge.future]);
  Future<void> two() async => await first;
  first = one();
  second = two();
  bridge.complete(second);
}
''');
    final program = '${work.path}/circle';
    final built = await command(['build', main, '-o', program]);
    expect((built.code, built.errors), (0, ''));
    final run = await runTestProgram(program);
    if (run == null) return;
    expect(
      run.stdout,
      '#0 main.running (main.dart:8)\n'
      '<asynchronous suspension>\n'
      '#1 main.one (main.dart:11)\n'
      '<asynchronous suspension>\n'
      '#2 main.two (main.dart:12)\n'
      '<asynchronous suspension>\n'
      '\n',
    );
  }, tags: 'native');

  test('a trace that is taken where no throw records one has lines', () async {
    final main = source('''
void dig() {
  print(StackTrace.current);
}

void main() {
  dig();
}
''');
    final program = '${work.path}/current';
    final built = await command(['build', main, '-o', program]);
    expect((built.code, built.errors), (0, ''));
    final run = await runTestProgram(program);
    if (run == null) return;
    expect(run.stdout, '#0 dig (main.dart:2)\n#1 main (main.dart:6)\n\n');
  }, tags: 'native');
}
