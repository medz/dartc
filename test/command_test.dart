library;

import 'dart:convert';
import 'dart:io';

import 'package:dartc_command/dartc_command.dart' as pub;
import 'package:dartc_driver/dartc_driver.dart'
    show StandardLibraries, runBuildHooks;
import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('dartc-command-'));
  tearDown(() => work.deleteSync(recursive: true));

  String source(String text) =>
      (File('${work.path}/main.dart')..writeAsStringSync(text)).path;

  test('help is given', () async {
    final help = await command(['--help']);
    expect(help.code, 0);
    expect(help.output, startsWith('Usage: dartc <source.dart> -o <output>'));
  });

  test('removed switches and invalid worker policies are rejected', () async {
    for (final option in [
      '--no-ssa',
      '--require-ssa',
      '--experimental-ssa',
      '--workers=2',
      '--parallel=',
      '--parallel=-1,auto',
      '--parallel=2,1',
      '--parallel=1,2,3',
      '--parallel=1,0x10',
    ]) {
      final result = await command(['main.dart', option, '-o', 'unused']);
      expect(result.code, 64);
      expect(result.errors, contains(option));
    }
  });

  test('a command that cannot be understood is refused', () async {
    final result = await command([source('void main() {}'), '--kind', 'x']);
    expect(result.code, 64);
    expect(result.errors, isNotEmpty);
  });

  test('default and strict builds both use SSA on this host', () async {
    final main = source("void main() { print('hello'); }");
    final program = '${work.path}/program';
    final label = target.label.replaceAll('_', '-');
    for (final strict in [false, true]) {
      final path = strict ? '$program-strict' : program;
      final built = await command([
        main,
        if (strict) '--only-ssa',
        '--report-backend',
        '-o',
        path,
      ]);
      expect(built, (
        code: 0,
        output: 'backend=ssa target=$label\n',
        errors: '',
      ));
      await expectRuns(path, output: 'hello\n');
    }
    expect(
      File('$program-strict').readAsBytesSync(),
      File(program).readAsBytesSync(),
    );

    // An unused supply neither reads the missing file nor adds a lookup.
    final unused = await command([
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

  test('the command of pub/ writes what a strict build writes', () async {
    final libraries = StandardLibraries.read(Directory.current.uri);
    for (final (fixture, kind) in [
      ('assets/bindings', 'exe'),
      ('library/numbers', 'object'),
      ('library/numbers', 'static'),
      ('library/bindings', 'shared'),
    ]) {
      final output = '${work.path}/$kind';
      final arguments = [
        File('test/$fixture.dart').absolute.path,
        '--kind=$kind',
        if (kind == 'exe') '--no-hooks' else '--header=$output.h',
        '-o',
        output,
      ];
      List<List<int>> written() => [
        File(output).readAsBytesSync(),
        if (kind != 'exe') File('$output.h').readAsBytesSync(),
      ];
      final strict = await command([...arguments, '--only-ssa']);
      expect(strict, (code: 0, output: '', errors: ''));
      final expected = written();
      final errors = StringBuffer();
      final code = await pub.runCommand(
        arguments,
        libraries,
        output: StringBuffer(),
        errors: errors,
      );
      expect((code, '$errors'), (0, ''));
      expect(written(), expected, reason: '$fixture as $kind');
    }
  });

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
    final built = await command([main, '-o', program]);
    expect((built.code, built.errors), (0, ''));
    await expectRuns(program, output: '17\n');
  }, tags: 'native');

  /// [An isolate that exhausts its stack is suspended](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12672-L12679).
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
    // official: catches the error, although the isolate cannot go on (#424).
    print('caught');
  } finally {
    print('finally');
  }
}
''');
    final program = '${work.path}/stack';
    final built = await command([main, '--only-ssa', '-o', program]);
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
    Future<int> depth(int kib) async {
      final run = await Process.run('/bin/sh', [
        '-c',
        r'ulimit -S -s "$1" && exec "$2"',
        'stack',
        '$kib',
        program,
      ]);
      expect(run.exitCode, 1);
      expect(run.stderr, 'Unhandled exception: stack exhausted\n');
      return int.parse(run.stdout.toString().trimRight().split('\n').last);
    }

    final small = await depth(512);
    expect(small, greaterThan(0));
    expect(await depth(1536), greaterThan(small));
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
    for (final strict in [false, true]) {
      final result = await command([
        main,
        if (strict) '--only-ssa',
        '--report-backend',
        '-o',
        path,
      ]);
      expect(result.code, 0, reason: result.errors);
      expect(result.output, startsWith('backend=ssa '));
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

  test(
    'the default build handles unsupported code and creates its directory',
    () async {
      final program = '${work.path}/missing/program';
      final built = await command([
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
        '--report-backend',
        '-o',
        program,
      ]);
      expect(built.code, 0, reason: built.errors);
      expect(built.output, startsWith('backend=legacy '));
      final ran = await Process.run(program, []);
      expect(ran.stdout, '24000003 [kept 0, kept 1, kept 2]\n5\n');
    },
  );

  test(
    "a dependency's build hook supplies its library, and is kept",
    () async {
      final dependency = Directory('test/hooks/c_add').absolute;
      File('${work.path}/pubspec.yaml').writeAsStringSync('''
name: app
environment:
  sdk: ^3.14.0
dependencies:
  c_add:
    path: ${jsonEncode(dependency.path)}
''');
      final pub = await Process.run(Platform.resolvedExecutable, [
        'pub',
        'get',
        '--offline',
      ], workingDirectory: work.path);
      expect(pub.exitCode, 0, reason: '${pub.stderr}');
      final main = source('''
import 'package:c_add/c_add.dart';

void main() => print(add(2, 3));
''');
      final program = '${work.path}/out/program';
      final built = await command([
        main,
        '--parallel',
        '--report-assets',
        '-o',
        program,
      ], checkOptions: (options) => expect(options.parallel, Parallelism.auto));
      expect(built.code, 0, reason: built.errors);
      expect(built.output, startsWith('build hook of c_add: ran\n'));
      final cached = await runBuildHooks(
        main,
        target.label,
        const {},
        (_, _, _) => fail('The unchanged hook was recompiled'),
        parallel: Parallelism.auto.toString(),
      );
      expect(cached.report, ['build hook of c_add: reused its last output']);
      await expectRuns(program, output: '5\n');
    },
    tags: 'native',
    timeout: const Timeout.factor(4),
  );

  for (final (arguments, told) in [
    (['--asset', 'x'], 'Expected --asset <id>=<supply>: x'),
    (
      ['--asset', 'x=process', '--asset', 'x=system:z'],
      '--asset x is given twice.',
    ),
    (['--asset', 'x=process', '--kind', 'shared'], 'are for executables.'),
    (['--no-hooks', '--kind', 'shared'], 'are for executables.'),
  ]) {
    test('${arguments.join(' ')} is refused', () async {
      final result = await command([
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
      'a function that needs ever larger types',
      'void main() { helper<int>(1); }\n'
          'void helper<T>(int n) { if (n > 0) helper<List<T>>(n - 1); }',
      'main.dart:2:36: Not supported yet: ',
    ),
  ]) {
    test('$name is reported at its position, and nothing written', () async {
      final program = '${work.path}/program';
      final result = await command([source(text), '--only-ssa', '-o', program]);
      expect(result.code, 1);
      expect(result.errors, contains(told));
      expect(File(program).existsSync(), isFalse);
    });
  }
}
