/// What a stack trace tells of the bodies that wait for an `async` one.
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  late Directory work;
  setUp(
    () => work = Directory(
      Directory.systemTemp
          .createTempSync('dartc-trace-')
          .resolveSymbolicLinksSync(),
    ),
  );
  tearDown(() => work.deleteSync(recursive: true));

  String source(String text) =>
      (File('${work.path}/main.dart')..writeAsStringSync(text)).path;

  /// What the program at [main] prints, where a file is only its name, or null
  /// if nothing here runs it.
  Future<String?> tracesOf(String main) async {
    final run = await runTestProgram(await build(main, tracesErrors: true));
    if (run == null) return null;
    expect((run.exitCode, run.stderr), (0, ''));
    return run.stdout.replaceAll('${File(main).absolute.parent.uri}', '');
  }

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
    final traces = await tracesOf(main);
    if (traces == null) return;
    String waiting(int line) =>
        '#0 deep (main.dart:3)\n'
        '<asynchronous suspension>\n'
        '#1 middle (main.dart:7)\n'
        '<asynchronous suspension>\n'
        '#2 main (main.dart:$line)\n'
        '<asynchronous suspension>\n'
        '\n';
    expect(
      traces,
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
    final traces = await tracesOf(main);
    if (traces == null) return;
    expect(
      traces,
      '#0 main.running (main.dart:8)\n'
      '<asynchronous suspension>\n'
      '#1 main.one (main.dart:11)\n'
      '<asynchronous suspension>\n'
      '#2 main.two (main.dart:12)\n'
      '<asynchronous suspension>\n'
      '\n',
    );
  }, tags: 'native');

  test('a function whose last call fails is in the trace', () async {
    final main = source('''
Never fail(List<int> list, int n) {
  if (n > 0) fail(list, n - 1);
  throw StateError('\$list');
}

// Each calls itself, so none becomes a part of its caller.
int count(List<int> list, int n) {
  if (n > 100) return count(list, n - 1) + 1;
  if (n > 3) fail(list, 1);
  return list.length + n;
}

int last(List<int> list, int n) {
  if (n > 100) return last(list, n - 1) + 1;
  print(n);
  return count(list, n + 9);
}

void main(List<String> arguments) {
  final list = [1, 2, arguments.length];
  try {
    print(last(list, 1) + last(list, 3) + count(list, 3) + count(list, 4));
  } catch (_, trace) {
    print(trace);
  }
}
''');
    final traces = await tracesOf(main);
    if (traces == null) return;
    expect(
      traces,
      '1\n'
      '#0 fail (main.dart:3)\n'
      '#1 count (main.dart:9)\n'
      '#2 last (main.dart:16)\n'
      '#3 main (main.dart:22)\n'
      '\n',
    );
  }, tags: 'native');

  test('last calls that go round take no stack for a trace', () async {
    final main = source('''
bool even(int n, int a) => n == 0 ? a > 0 : odd(n - 1, a ^ n);
bool odd(int n, int a) => n == 0 ? a < 0 : even(n - 1, a ^ n * 3);

final steps = [one, two];
int one(int n, int a) => n == 0 ? a : steps[a & 1](n - 1, a + n);
int two(int n, int a) => n == 0 ? a : pass(n - 1, a * 3);
int pass(int n, int a) {
  if (n == 7) print('seven');
  return steps[n & 1](n, a);
}

void main(List<String> arguments) {
  final n = 10000000 + arguments.length;
  print(even(n, 1) || odd(n, 1));
  print(one(n, 1) != 0);
}
''');
    final output = await tracesOf(main);
    if (output != null) expect(output, endsWith('true\n'));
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
    final traces = await tracesOf(main);
    if (traces == null) return;
    expect(traces, '#0 dig (main.dart:2)\n#1 main (main.dart:6)\n\n');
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
    final traces = await tracesOf(main);
    if (traces == null) return;
    expect(
      traces,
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
    final traces = await tracesOf(main);
    if (traces == null) return;
    // The line is one of the library.
    expect(
      traces,
      matches(
        r'^#0 _ListIterator\.current \(dart:core/list\.dart:\d+\)\n'
        r'#1 main\.<anonymous closure> \(main\.dart:11\)\n',
      ),
    );
  }, tags: 'native');

  test('a frame names all of where its source lies', () async {
    final below = Directory('${work.path}/a b')..createSync();
    final other = File('${below.path}/main.dart')
      ..writeAsStringSync("Never fail() => throw 'none';");
    final main = source('''
import 'a b/main.dart' as other;
void main() {
  try {
    other.fail();
  } catch (_, trace) {
    print(trace);
  }
}
''');
    final run = await runTestProgram(await build(main, tracesErrors: true));
    if (run == null) return;
    expect((run.exitCode, run.stderr), (0, ''));
    expect(
      run.stdout,
      '#0 fail (${other.absolute.uri}:1)\n'
      '#1 main (${File(main).absolute.uri}:4)\n\n',
    );
  }, tags: 'native');

  test('the body of a constructor keeps those around it', () async {
    final main = source('''
class A {
  A(int n) {
    print(StackTrace.current);
  }
}
class B extends A {
  B(super.n) : super();
}
class C extends A {
  C(int n)
    :
      super(n * n + 1) {
    print(StackTrace.current);
  }
  C.to(int n)
    :
      this(n * n + 2);
}
void main(List<String> arguments) {
  final n = arguments.length;
  B(n);
  C(n);
  C.to(n);
}
''');
    final traces = await tracesOf(main);
    if (traces == null) return;
    expect(
      traces,
      '#0 A.new (main.dart:3)\n'
      '#1 B.new (main.dart:7)\n'
      '#2 main (main.dart:21)\n'
      '\n'
      '#0 A.new (main.dart:3)\n'
      '#1 C.new (main.dart:12)\n'
      '#2 main (main.dart:22)\n'
      '\n'
      '#0 C.new (main.dart:13)\n'
      '#1 main (main.dart:22)\n'
      '\n'
      '#0 A.new (main.dart:3)\n'
      '#1 C.new (main.dart:12)\n'
      '#2 C.to (main.dart:17)\n'
      '#3 main (main.dart:23)\n'
      '\n'
      '#0 C.new (main.dart:13)\n'
      '#1 C.to (main.dart:17)\n'
      '#2 main (main.dart:23)\n'
      '\n',
    );
  }, tags: 'native');

  test('each line is told with the source that has it', () async {
    File('${work.path}/a.dart').writeAsStringSync('''
class A {
  final int value = fail();
}

int fail() => throw 'none';
int dig(int n) => n == 0 ? fail() : dig(n - 1) + 1;
''');
    File('${work.path}/b.dart').writeAsStringSync('''
import 'a.dart';



int fail() => throw 'none';
int dig(int n) => n == 0 ? fail() : dig(n - 1) + 1;

mixin M {
  final int mixed = fail();
}
''');
    final main = source('''
import 'a.dart' as a;
import 'b.dart' as b;

class B extends a.A {
  final int other;
  B(this.other);
}

abstract class Digs {
  int go(int n);
}

final class First implements Digs {
  int go(int n) => b.dig(n);
}

final class Second implements Digs {
  int go(int n) =>
      b.dig(n);
}

void tell(Object? Function() run) {
  try {
    run();
  } catch (_, trace) {
    print(trace);
  }
}

void main(List<String> arguments) {
  final n = arguments.length;
  tell(() => B(n));
  tell(() => a.dig(n));
  tell(() => b.dig(n));
  for (final digs in [First(), Second()]) {
    tell(() => digs.go(n));
  }
  tell(() => C.to(n));
  tell(() => D(n));
}

class C extends a.A {
  final int other;
  C(this.other)
    : assert(other >= 0),
      super();
  C.to(int n)
    :
      this(n);
}

class D with b.M {
  final int other;
  D(this.other);
}
''');
    final traces = await tracesOf(main);
    if (traces == null) return;
    String told(String calls, int line) =>
        '$calls'
        '#${calls.split('\n').length - 1} main.<anonymous closure> (main.dart:$line)\n'
        '#${calls.split('\n').length} tell (main.dart:24)\n'
        '#${calls.split('\n').length + 1} main (main.dart:$line)\n\n';
    String dug(String file) => '#0 fail ($file:5)\n#1 dig ($file:6)\n';
    expect(
      traces,
      told(
            '#0 fail (a.dart:5)\n'
            '#1 A.value (a.dart:2)\n'
            '#2 A.new (a.dart:1)\n'
            '#3 B.new (main.dart:6)\n',
            32,
          ) +
          told(dug('a.dart'), 33) +
          told(dug('b.dart'), 34) +
          told('${dug('b.dart')}#2 First.go (main.dart:14)\n', 36) +
          told('${dug('b.dart')}#2 Second.go (main.dart:19)\n', 36) +
          told(
            '#0 fail (a.dart:5)\n'
            '#1 A.value (a.dart:2)\n'
            '#2 A.new (a.dart:1)\n'
            '#3 C.new (main.dart:46)\n'
            '#4 C.to (main.dart:49)\n',
            38,
          ) +
          told(
            '#0 fail (b.dart:5)\n'
            '#1 M.mixed (b.dart:9)\n'
            '#2 D.new (main.dart:54)\n',
            39,
          ),
    );
  }, tags: 'native');

  test('a program from build names only functions', () async {
    final main = source('''
int dig(int n) => n == 0 ? throw 'none' : dig(n - 1) + 1;

void main(List<String> arguments) {
  try {
    dig(2 + arguments.length);
  } catch (_, trace) {
    print(trace);
  }
}
''');
    final program = '${work.path}/names';
    final built = await command(['build', main, '-o', program]);
    expect((built.code, built.errors), (0, ''));
    final run = await runTestProgram(program);
    if (run == null) return;
    expect((run.exitCode, run.stderr), (0, ''));
    expect(run.stdout, startsWith('#0 dig\n#1 dig\n'));
  }, tags: 'native');
}
