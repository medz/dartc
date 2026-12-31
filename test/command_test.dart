library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('dartc-command-'));
  tearDown(() => work.deleteSync(recursive: true));

  String source(String text) =>
      (File('${work.path}/main.dart')..writeAsStringSync(text)).path;

  test('unknown switches and invalid counts are rejected', () async {
    for (final (option, told) in [
      ('--none', '--none'),
      for (final n in ['', '0', '-1', 'auto', '0x10', '1,2'])
        ('--threads=$n', 'of 1 or more: $n'),
    ]) {
      final result = await command([
        'build',
        'main.dart',
        option,
        '-o',
        'unused',
      ]);
      expect(result.code, 64);
      expect(result.errors, contains(told));
    }
  });

  // As `dart pub global activate` runs it: from a snapshot, for which no build
  // hook has run.
  test('without its library the command says how to install', () async {
    final snapshot = '${work.path}/dartc.dill';
    final compile = await Process.run(Platform.resolvedExecutable, [
      ...['compile', 'kernel', '-o', snapshot, 'pub/dartc/bin/dartc.dart'],
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stderr}');
    final run = await Process.run(Platform.resolvedExecutable, [snapshot]);
    expect((run.exitCode, run.stdout), (1, ''));
    expect(run.stderr, contains('dart install dartc'));
  });

  test('a command that cannot be understood is refused', () async {
    final result = await command([
      'build',
      source('void main() {}'),
      '--emit',
      'x',
    ]);
    expect(result.code, 64);
    expect(result.errors, isNotEmpty);
  });

  test('an unused supply changes nothing', () async {
    final main = source("void main() { print('hello'); }");
    final program = '${work.path}/program';
    expect(await command(['build', main, '-o', program]), (
      code: 0,
      output: '',
      errors: '',
    ));
    await expectRuns(program, output: 'hello\n');

    // An unused supply neither reads the missing file nor adds a lookup.
    final unused = await command([
      'build',
      main,
      '--asset',
      'extra=${work.path}/missing',
      '--report-assets',
      '-o',
      '$program-unused',
    ]);
    expect(unused, (
      code: 0,
      output: 'extra: not referenced, left out\n',
      errors: '',
    ));
    expect(
      File('$program-unused').readAsBytesSync(),
      File(program).readAsBytesSync(),
    );
    expect(Directory('${work.path}/lib').existsSync(), isFalse);
  }, tags: 'native');

  test('a catch keeps the error that it binds', () async {
    final main = source('''
int classify(bool typeError) => typeError ? 17 : -1;

int read(Object? value) {
  try {
    if (value == null) return 0;
    return value as int;
  } catch (error) {
    return classify(error is TypeError);
  }
}
void main() { print(read('x')); }
''');
    final program = '${work.path}/caught';
    final built = await command(['build', main, '-o', program]);
    expect((built.code, built.errors), (0, ''));
    await expectRuns(program, output: '17\n');
  }, tags: 'native');

  test('an uncaught error has its trace where a program records it', () async {
    const none = 'Unhandled exception:\nnone\n';
    for (final (name, body, report) in [
      ('unrecorded', 'dig(3 + arguments.length);', none),
      (
        'recorded',
        'try { dig(2 + arguments.length); } catch (_, trace) { print(trace); } '
            'dig(3 + arguments.length);',
        '$none#0 dig (main.dart:2)\n',
      ),
      (
        'untold',
        'try { dig(2); } catch (_, trace) { print(trace); } throw Untold();',
        'Unhandled exception\n#0 main (main.dart:8)\n',
      ),
      (
        'async',
        'await null; await wait(3 + arguments.length);',
        '$none#0 wait (main.dart:5)\n',
      ),
      (
        'timer',
        'Timer(.zero, () => dig(3 + arguments.length));',
        '$none#0 dig (main.dart:2)\n',
      ),
    ]) {
      final main = source('''
import 'dart:async';
void dig(int depth) { if (depth == 0) throw 'none'; dig(depth - 1); }
class Untold { String toString() => throw 'no text'; }
Future<void> wait(int depth) async {
  if (depth == 0) throw 'none';
  await wait(depth - 1);
}
void main(List<String> arguments) ${name == 'async' ? 'async ' : ''}{ $body }
''');
      final program = '${work.path}/$name';
      final built = await command(['build', main, '-o', program]);
      expect((built.code, built.errors), (0, ''));
      final run = await runTestProgram(program);
      if (run == null) return;
      expect(run.exitCode, 1, reason: name);
      expect(
        run.stderr,
        name == 'unrecorded' ? report : startsWith(report),
        reason: name,
      );
    }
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

  /// [An isolate that exhausts its stack is suspended](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L12674-L12681).
  test('a stack exhausted at the process limit ends the program', () async {
    final main = source('''
int visit(int n) {
  if (n % 1000 == 0) print(n);
  return visit(n + 1) + 1;
}

void main() {
  try {
    print(visit(1));
  } on StackOverflowError {
    print('caught');
  } finally {
    print('finally');
  }
}
''');
    final program = '${work.path}/stack';
    final built = await command(['build', main, '-o', program]);
    expect((built.code, built.errors), (0, ''));
    if (Platform.isLinux) {
      final imports = await Process.run('nm', [
        '-D',
        '--undefined-only',
        program,
      ]);
      expect(imports.exitCode, 0, reason: '${imports.stderr}');
      expect(
        imports.stdout,
        isNot(matches(RegExp(r'\b(pthread_getattr_np|getrlimit|prlimit64)\b'))),
      );
    }
    Future<int> depth([int? kib]) async {
      final run = (await runTestProgram(
        kib == null ? program : '/bin/sh',
        arguments: [
          if (kib != null) ...[
            '-c',
            r'ulimit -S -s "$1" && exec "$2"',
            ...['stack', '$kib', program],
          ],
        ],
      ))!;
      expect(run.exitCode, 1);
      expect(run.stderr, 'Unhandled exception: stack exhausted\n');
      return int.parse(run.stdout.trimRight().split('\n').last);
    }

    // Windows reads the limit from the program.
    if (Platform.isWindows) {
      expect(await depth(), greaterThan(0));
      return;
    }
    final small = await depth(512);
    expect(small, greaterThan(0));
    expect(await depth(1536), greaterThan(small));
  }, tags: 'native');

  /// The stack is watched in a program that writes nothing else, where the
  /// service that tells of its end is the only one to write.
  test('a program that writes nothing tells of its exhausted stack', () async {
    final main = source('''
int visit(int n) => visit(n + 1) + 1;

void main() {
  visit(1);
}
''');
    final program = '${work.path}/silent';
    final built = await command(['build', main, '-o', program]);
    expect((built.code, built.errors), (0, ''));
    final run = (await runTestProgram(program))!;
    expect(
      (run.exitCode, run.stdout, run.stderr),
      (1, '', 'Unhandled exception: stack exhausted\n'),
    );
    if (!Platform.isLinux) return;
    // Nobody reads what it tells, and it still ends by itself: the reader of
    // the pipe is gone before the program starts. A test would hand on that it
    // ignores the signal of such a pipe, which a shell cannot take back.
    final unheard = (await runTestProgram(
      '/bin/sh',
      arguments: [
        '-c',
        r'mkfifo "$1" && { : < "$1" & } && exec 3> "$1" && wait && '
            r'env --default-signal=PIPE "$2" 2>&3; echo $?',
        ...['unheard', '${work.path}/pipe', program],
      ],
    ))!;
    expect(unheard.stdout, '1\n');
  }, tags: 'native');

  test('a checked argument bounds a loop with a continue edge', () async {
    final main = source('''
int odds(List<String> args) {
  try {
    final n = int.parse(args.single);
    var total = 0;
    for (var i = 0; i < n; i++) {
      if ((i & 1) == 0) continue;
      total += i;
    }
    return total;
  } on StateError {
    return -1;
  } on FormatException {
    return -2;
  }
}
void main(List<String> args) => print(odds(args));
''');
    final path = '${work.path}/odds';
    final result = await command(['build', main, '-o', path]);
    expect(result.code, 0, reason: result.errors);
    for (final (args, answer) in [
      (<String>[], -1),
      (['0', '1'], -1),
      (['0x'], -2),
      (['a'], -2),
      (['0x`'], -2),
      (['-0X10000000000000000'], -2),
      (['9223372036854775808'], -2),
      (['-9223372036854775808'], 0),
      (['0xffffffffffffffff'], 0),
      (['+9'], 16),
      (['0xA'], 25),
    ]) {
      final run = await runTestProgram(path, arguments: args);
      expect(run, (
        exitCode: 0,
        stdout: '$answer\n',
        stderr: '',
      ), reason: '$args');
    }
  }, tags: 'native');

  test('stderr takes any object as a line', () async {
    final program = await build(
      source('''
import 'dart:io';
void main(List<String> args) => stderr
  ..writeln(args.length)
  ..writeln(args);
'''),
    );
    expect(await runTestProgram(program, arguments: ['a', 'b']), (
      exitCode: 0,
      stdout: '',
      stderr: '2\n[a, b]\n',
    ));
  }, tags: 'native');

  if (Platform.isLinux) {
    test('print returns when stdout has lost its reader', () async {
      final program = await build(source("void main() => print('hello');"));
      // Open the FIFO for writing, then close its only reader before exec.
      final run = await Process.run('sh', [
        '-ec',
        r'mkfifo out; exec 3<>out >out 3>&-; exec "$1"',
        'sh',
        program,
      ], workingDirectory: work.path);
      expect((run.exitCode, run.stderr), (0, ''));
    }, tags: 'native');
  }

  test('a build ends at ever larger types and creates its directory', () async {
    final program = '${work.path}/missing/program';
    final built = await command([
      'build',
      source(r'''
int depth<T>(int n) => n == 0 ? 0 : 1 + depth<List<T>>(n - 1);

final kept = List.generate(3, (i) => 'kept $i');

void main() {
  var sum = kept.length;
  for (var i = 0; i < 3000000; i++) {
    sum += List.filled(8, i).length;
  }
  print('$sum $kept');
  print(depth<int>(5));
}
'''),
      '-o',
      program,
    ]);
    expect(built.code, 0, reason: built.errors);
    await expectRuns(program, output: '24000003 [kept 0, kept 1, kept 2]\n5\n');
  });

  for (final (arguments, told) in [
    (['--asset', 'x'], 'Expected --asset <id>=<supply>: x'),
    (
      ['--asset', 'x=process', '--asset', 'x=system:z'],
      '--asset x is given twice.',
    ),
    (['--asset', 'x=process', '--emit', 'shared'], 'is for programs.'),
    (['--no-hooks', '--emit', 'shared'], 'is for programs.'),
  ]) {
    test('${arguments.join(' ')} is refused', () async {
      final result = await command([
        'build',
        source('void main() {}'),
        ...arguments,
        '-o',
        '${work.path}/out',
      ]);
      expect(result.code, 64);
      expect(result.errors, contains(told));
    });
  }

  for (final (name, text, told) in [
    ('an error', "void main() { int x = 'a'; }", 'main.dart:1:23: '),
    (
      'a handle among the variable arguments of C',
      "import 'dart:ffi'; void main() => f(1); "
          '@Native<Void Function(VarArgs<(Handle,)>)>() '
          'external void f(Object o);',
      'main.dart:1:35: error: not supported yet: ',
    ),
    (
      'a refused call of a static member',
      "import 'dart:ffi'; void main() => C.f(1); class C { "
          '@Native<Void Function(VarArgs<(Handle,)>)>() '
          'external static void f(Object o); }',
      'main.dart:1:35: error: not supported yet: calling an external function',
    ),
    (
      'a getter that cannot call its function of C',
      "import 'dart:ffi'; void main() => print(f); "
          '@Native<Pointer<Void> Function(Size)>() '
          'external Pointer<Void> get f;',
      'main.dart:1:41: error: not supported yet: ',
    ),
    (
      'a class with too many combinations of numbers',
      'class C<A, B, D>(final Object? value); '
          'void each(void Function<T>() f) { '
          'f<int>(); f<double>(); f<bool>(); f<num>(); f<Null>(); f<String>(); } '
          'void main() => each(<A>() => each(<B>() => each(<D>() => '
          'print(C<A, B, D>(null).value))));',
      'main.dart:1:7: error: not supported yet: a class with more than ',
    ),
  ]) {
    test('$name is reported at its position, and nothing written', () async {
      final program = '${work.path}/program';
      final result = await command(['build', source(text), '-o', program]);
      expect(result.code, 1);
      expect(result.errors, contains(told));
      expect(File(program).existsSync(), isFalse);
    });
  }
}
