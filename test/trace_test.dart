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

  test('a frame names its library, and a file only by its name', () async {
    final programs = <List<int>>[];
    for (final directory in ['one', 'other']) {
      final below = Directory('${work.path}/$directory')..createSync();
      // The table of names holds only ASCII, so the name is as in its URI.
      File('${below.path}/h\u00e4m.dart').writeAsStringSync(
        "@pragma('vm:never-inline') void ham() => throw 'none';",
      );
      final main = File('${below.path}/main.dart')
        ..writeAsStringSync(
          "import 'h\u00e4m.dart'; "
          'void main() { try { ham(); } catch (_, trace) { print(trace); } }',
        );
      final program = '${below.path}/program';
      final built = await command(['build', main.path, '-o', program]);
      expect((built.code, built.errors), (0, ''));
      final run = await runTestProgram(program);
      if (run == null) return;
      expect(run.stdout, startsWith('#0 ham (h%C3%A4m.dart:1)\n'));
      expect(run.stdout, contains(' main (main.dart:1)\n'));
      programs.add(File(program).readAsBytesSync());
    }
    expect(programs.first, programs.last);
  }, tags: 'native');

  test('a frame has the line of its call, also of one that is gone', () async {
    final main = source('''
int n = 1;
Never boom() => throw 'none';
void viaPart() => boom();
int small(int x) {
  if (x > 0) viaPart();
  return x;
}
class C {
  void m() => boom();
}
void show(void Function() body) {
  try {
    body();
  } catch (_, trace) {
    print(trace);
  }
}
void main() {
  show(() {
    n = small(n);
  });
  show(() {
    C()
        .m();
  });
}
''');
    final program = '${work.path}/lines';
    final built = await command(['build', main, '-o', program]);
    expect((built.code, built.errors), (0, ''));
    final run = await runTestProgram(program);
    if (run == null) return;
    expect(
      run.stdout,
      '#0 boom (main.dart:2)\n'
      '#1 viaPart (main.dart:3)\n'
      '#2 small (main.dart:5)\n'
      '#3 main.<anonymous closure> (main.dart:20)\n'
      '#4 show (main.dart:13)\n'
      '#5 main (main.dart:19)\n'
      '\n'
      '#0 boom (main.dart:2)\n'
      '#1 C.m (main.dart:9)\n'
      '#2 main.<anonymous closure> (main.dart:24)\n'
      '#3 show (main.dart:13)\n'
      '#4 main (main.dart:22)\n'
      '\n',
    );
  }, tags: 'native');

  test('a call that a choice by class replaces keeps its frame', () async {
    final main = source('''
void show(void Function() body) {
  try {
    body();
  } catch (_, trace) {
    print(trace);
  }
}
void main(List<String> arguments) {
  final iterators = [<int>[].iterator, <int>{}.iterator];
  show(() {
    print(iterators[arguments.length].current + 1);
  });
}
''');
    final program = '${work.path}/chosen';
    final built = await command(['build', main, '-o', program]);
    expect((built.code, built.errors), (0, ''));
    final run = await runTestProgram(program);
    if (run == null) return;
    // The line is one of the library.
    expect(
      run.stdout,
      matches(
        r'^#0 _ListIterator\.current \(dart:core/list\.dart:\d+\)\n'
        r'#1 main\.<anonymous closure> \(main\.dart:11\)\n',
      ),
    );
  }, tags: 'native');
}
