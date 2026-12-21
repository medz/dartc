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
    final macos = target.system == .macos;
    final original = macos ? r'lib add$LIB.dylib' : r'lib add$LIB.so';
    final name = macos ? original : 'lib add@LIB.so';
    final system = target.system == .macos
        ? '/usr/lib/libSystem.B.dylib'
        : 'libc.so.6';

    Future<String> buildAsset({required bool strict}) async {
      final library = '${work.path}/$original';
      final compiled = await command([
        File('test/assets/add.dart').absolute.path,
        '--kind',
        'shared',
        if (strict) '--only-ssa',
        '--report-backend',
        '-o',
        library,
      ]);
      expect(compiled.code, 0, reason: compiled.errors);
      expect(
        compiled.output,
        'backend=ssa target=${target.label.replaceAll('_', '-')}\n',
      );
      return library;
    }

    final backend = 'backend=ssa target=${target.label.replaceAll('_', '-')}';

    Future<List<String>> buildProgram(
      String fixture,
      String output,
      List<String> supplies, {
      required bool strict,
    }) async {
      final built = await command([
        File('test/assets/$fixture.dart').absolute.path,
        '--no-hooks',
        for (final supply in supplies) ...['--asset', supply],
        if (strict) '--only-ssa',
        '--report-assets',
        '--report-backend',
        '-o',
        output,
      ]);
      expect(built.code, 0, reason: built.errors);
      final lines = built.output.trimRight().split('\n');
      expect(lines.removeLast(), backend, reason: built.errors);
      return lines;
    }

    for (final strict in [false, true]) {
      group(strict ? 'strict' : 'default', () {
        test('a native name cannot select a different UTF-8 symbol', () async {
          final program = '${work.path}/program';
          for (final (body, line, problem) in [
            (
              r"""
@Native<Int32 Function(Int32)>(assetId: 'image', symbol: 'abs\uD800')
external int value(int x);
void main() { print(value(-1)); }
""",
              4,
              'an unpaired surrogate',
            ),
            (
              r"""
void main() {
  final lib = DynamicLibrary.codeAsset('image');
  final f = lib.lookupFunction<Int32 Function(Int32), int Function(int)>('abs\x00more');
  print(f(-1));
}
""",
              4,
              'NUL',
            ),
          ]) {
            final main = source("import 'dart:ffi';\n$body");
            final built = await command([
              main,
              '--asset',
              'image=process',
              '--no-hooks',
              if (strict) '--only-ssa',
              '-o',
              program,
            ]);
            expect(built.code, 1, reason: body);
            final path = File(main).resolveSymbolicLinksSync();
            expect(built.errors, startsWith('$path:$line:'));
            expect(built.errors, contains('a native name containing $problem'));
            expect(File(program).existsSync(), isFalse);
          }
        });

        test(
          'a bundled library is found beside the moved executable',
          () async {
            final library = await buildAsset(strict: false);
            final out = Directory('${work.path}/out')..createSync();
            final report = await buildProgram(
              'program',
              '${out.path}/program',
              [
                'explicit=process',
                'package:example/add=$library',
                'package:example/unused=${work.path}/missing',
              ],
              strict: strict,
            );
            expect(report, [
              'explicit: the process',
              'package:example/add: lib/$name, from $library',
              'package:example/unused: not referenced, left out',
              'unsupplied: no supply, looked up in the process',
            ]);
            File(library).deleteSync();
            // A literal directory name must not be expanded by dlopen.
            final moved = out.renameSync(
              '${work.path}/a path with spaces \$LIB',
            );
            // A launcher outside the bundle must not change its library root.
            final program = '${work.path}/launcher';
            Link(program).createSync('${moved.path}/program');
            final run = await Process.run(program, const []);
            expect(
              (run.exitCode, run.stdout),
              (0, '142\n42\n42\n5\ntrue\n'),
              reason: '${run.stderr}',
            );
            File('${moved.path}/lib/$name').deleteSync();
            // The executable's path with links resolved, as on macOS for /var.
            final real = moved.resolveSymbolicLinksSync();
            final missing = await Process.run(program, const []);
            final message =
                "Couldn't load asset package:example/add, "
                'placed at lib/$name ($real/lib/$name): ';
            expect(missing.exitCode, isNot(0));
            expect(missing.stdout, isEmpty);
            expect(missing.stderr, matches('${RegExp.escape(message)}\\S'));
          },
          tags: 'native',
        );

        test('codeAsset uses its ID and shares the loaded image', () async {
          final library = await buildAsset(strict: true);
          final output = '${work.path}/out/program';
          const missing = 'dartc_missing_library';
          // These sort in opposite orders as UTF-16 and UTF-8.
          const bmp = 'key-\uE000', supplementary = 'key-\u{10000}';
          final report = await buildProgram('code_asset', output, [
            'bundle=$library',
            'c=process',
            'libc=system:$system',
            'broken=system:$missing',
            '$supplementary=$library',
            '$bmp=process',
          ], strict: strict);
          expect(
            report,
            containsAllInOrder([
              'broken: the system library $missing',
              'bundle: lib/$name, from $library',
              'c: the process',
              'libc: the system library $system',
            ]),
          );
          expect(
            Directory('${work.path}/out/lib').listSync().map((f) => f.path),
            ['${work.path}/out/lib/$name'],
          );
          for (final (ids, expected) in [
            for (final id in ['bundle', supplementary])
              ([id], '142\ntrue\n242\n'),
            for (final id in ['libc', 'c', bmp]) ([id], '42\ntrue\n42\n'),
            (['bundle', bmp], '142\nfalse\n42\n'),
            ([supplementary, 'bundle'], '142\ntrue\n242\n'),
            (['c', supplementary], '42\nfalse\n142\n'),
          ]) {
            final result = await runTestProgram(output, arguments: ids);
            expect(result, (
              exitCode: 0,
              stdout: expected,
              stderr: '',
            ), reason: ids.join(' then '));
          }
          final placed = File('${work.path}/out/lib/$name');
          final real = placed.resolveSymbolicLinksSync();
          placed.deleteSync();
          final failure =
              "Couldn't load asset broken, "
              'from the system library $missing ($missing): ';
          for (final (id, reason) in [
            ('absent', contains("No asset with id 'absent' found.")),
            ('broken', matches('${RegExp.escape(failure)}\\S')),
            (
              'bundle',
              contains(
                "Couldn't load asset bundle, placed at lib/$name ($real): ",
              ),
            ),
          ]) {
            final result = await runTestProgram(output, arguments: [id]);
            expect(result!.exitCode, isNot(0));
            expect(result.stdout, isEmpty);
            expect(result.stderr, reason);
          }
        }, tags: 'native');

        test('runtime IDs also work with fewer supply kinds', () async {
          final library = await buildAsset(strict: true);
          final output = '${work.path}/out/program';
          const missing = 'no_such_library';
          for (final (supply, expected) in [
            ('system:$system', '42\ntrue\n42\n'),
            ('process', '42\ntrue\n42\n'),
            (library, '142\ntrue\n242\n'),
          ]) {
            await buildProgram('code_asset', output, [
              'first=$supply',
              'second=system:$missing',
            ], strict: strict);
            final found = await runTestProgram(output, arguments: ['first']);
            expect(found, (exitCode: 0, stdout: expected, stderr: ''));
            final bad = await runTestProgram(output, arguments: ['second']);
            expect(bad!.exitCode, isNot(0));
            expect(bad.stdout, isEmpty);
            expect(
              bad.stderr,
              contains(
                "Couldn't load asset second, "
                'from the system library $missing ($missing): ',
              ),
            );
          }
        }, tags: 'native');

        test('a named supply returns a double to Dart math', () async {
          final output = '${work.path}/out/program';
          await buildProgram('bindings', output, [
            'counter=system:$system',
            'global=system:$system',
          ], strict: strict);
          await expectRuns(output, output: 'true\n');
        }, tags: 'native');

        test('binds on first use and places only known requests', () async {
          final library = await buildAsset(strict: strict);
          final output = '${work.path}/out/program';
          final report = await buildProgram('bindings', output, [
            'counter=$library',
            'global=process',
            'extra=${work.path}/unused',
          ], strict: strict);
          expect(report, [
            'absent: no supply, no named code asset',
            'counter: lib/$name, from $library',
            'extra: not referenced, left out',
            'global: the process',
          ]);
          expect(await runTestProgram(output, arguments: ['run']), (
            exitCode: 0,
            stdout: '100\n307\n407\n507\n607\n707\n809\n1\n',
            stderr: '0\n',
          ));
          final placed = File('${work.path}/out/lib/$name');
          final unresolved = await Process.run(output, ['no', 'symbol']);
          final message =
              "Couldn't resolve missingCounterSymbol for asset counter, "
              'placed at lib/$name (${placed.resolveSymbolicLinksSync()}): ';
          expect(unresolved.exitCode, isNot(0));
          expect(unresolved.stdout, isEmpty);
          expect(unresolved.stderr, matches('${RegExp.escape(message)}\\S'));
          placed.deleteSync();
          await expectRuns(output, output: 'true\n');
        }, tags: 'native');
      });
    }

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
      'what pub/ does not support yet',
      'void main() { var s = 0; do { s++; } while (s < 3); }',
      'main.dart:1:26: Not supported yet: ',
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
