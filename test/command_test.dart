library;

import 'dart:convert';
import 'dart:io';

import 'package:dartc_driver/dartc_driver.dart' show runBuildHooks;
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
  }, tags: 'native');

  test('inlining preserves a catch that uses the error', () async {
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
    // The bound error needs the existing compiler. Only a catch that
    // actually runs can enter the SSA body with the result of the test.
    final program = await buildMixed(
      File(main).resolveSymbolicLinksSync(),
      const {'classify'},
      calledFromLegacy: const {'classify'},
    );
    await expectRuns(program, output: '17\n');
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
        source('void main() { var s = 0; do { s++; } while (s < 3); }'),
        '--report-backend',
        '-o',
        program,
      ]);
      expect(built.code, 0, reason: built.errors);
      final backend = RegExp(r'^backend=(\w+) ').firstMatch(built.output)?[1];
      expect(backend, isIn(['legacy', 'mixed']));
      expect(File(program).existsSync(), isTrue);
    },
  );

  group('code assets', () {
    test('a bundled library is found beside the moved executable', () async {
      final name = target.system == .macos ? 'libadd.dylib' : 'libadd.so';
      final library = '${work.path}/$name';
      final compiled = await command([
        File('test/assets/add.dart').absolute.path,
        '--kind',
        'shared',
        '-o',
        library,
      ]);
      expect(compiled.code, 0, reason: compiled.errors);
      final out = Directory('${work.path}/out')..createSync();
      final built = await command([
        File('test/assets/program.dart').absolute.path,
        '--asset',
        'package:example/add=$library',
        '--asset',
        'package:example/unused=$library',
        '--report-assets',
        '-o',
        '${out.path}/program',
      ]);
      expect(built.code, 0, reason: built.errors);
      expect(built.output.split('\n'), [
        'package:example/add: lib/$name, from $library',
        'package:example/unused: not referenced, left out',
        '',
      ]);
      final moved = out.renameSync('${work.path}/a path with spaces');
      final program = '${moved.path}/program';
      final run = await Process.run(program, const []);
      expect(
        (run.exitCode, run.stdout),
        (0, '5\ntrue\n'),
        reason: '${run.stderr}',
      );
      File('${moved.path}/lib/$name').deleteSync();
      // The executable's path with links resolved, as on macOS for /var.
      final real = moved.resolveSymbolicLinksSync();
      final missing = await Process.run(program, const []);
      expect(missing.exitCode, isNot(0));
      expect(
        missing.stderr,
        contains(
          "Couldn't load asset package:example/add, placed at lib/$name "
          '($real/lib/$name): ',
        ),
      );
    }, tags: 'native');

    test('a missing library file is refused, and nothing written', () async {
      final program = '${work.path}/program';
      final built = await command([
        File('test/assets/program.dart').absolute.path,
        '--asset',
        'package:example/add=${work.path}/none.so',
        '-o',
        program,
      ]);
      expect(built.code, 1);
      expect(
        built.errors,
        'Asset package:example/add: ${work.path}/none.so does not exist.\n',
      );
      expect(File(program).existsSync(), isFalse);
    });
  });

  test('DynamicLibrary.codeAsset finds the process', () async {
    final program = '${work.path}/program';
    final built = await command([
      File('test/assets/code_asset.dart').absolute.path,
      '--asset',
      'c=process',
      '-o',
      program,
    ]);
    expect(built.code, 0, reason: built.errors);
    expect(Directory('${work.path}/lib').existsSync(), isFalse);
    final run = await Process.run(program, const []);
    expect(
      (run.exitCode, run.stdout),
      (0, 'true\ntrue\n'),
      reason: '${run.stderr}',
    );
  }, tags: 'native');

  test("a dependency's build hook supplies its library, and is kept", () async {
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
  }, tags: 'native');

  for (final (arguments, told) in [
    (['--only-ssa', '--kind', 'object'], 'are for executables.'),
    (['--asset', 'x'], 'Expected --asset <id>=<supply>: x'),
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
      'what pub/ does not support yet',
      'void main() { var s = 0; do { s++; } while (s < 3); }',
      'main.dart:1:26: Not supported yet: `do {s++;} while (s < 3);`',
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
