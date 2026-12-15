library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

import 'support/compile.dart';

typedef _Result = ({int code, String output, String errors});

/// Runs the `dartc` command with [arguments].
Future<_Result> _dartc(
  List<String> arguments, {
  void Function(CompileOptions)? checkOptions,
}) async {
  final output = StringBuffer(), errors = StringBuffer();
  final code = await runCommand(
    arguments,
    output: output,
    errors: errors,
    sdk: (options) {
      checkOptions?.call(options);
      return packagedSdkFor(options);
    },
  );
  return (code: code, output: '$output', errors: '$errors');
}

void main() {
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('dartc-command-'));
  tearDown(() => work.deleteSync(recursive: true));

  String source(String text) =>
      (File('${work.path}/main.dart')..writeAsStringSync(text)).path;

  test('help is given', () async {
    final help = await _dartc(['--help']);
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
      final result = await _dartc(['main.dart', option, '-o', 'unused']);
      expect(result.code, 64);
      expect(result.errors, contains(option));
    }
  });

  test('a command that cannot be understood is refused', () async {
    final result = await _dartc([source('void main() {}'), '--kind', 'x']);
    expect(result.code, 64);
    expect(result.errors, isNotEmpty);
  });

  test('default and strict builds both use SSA on this host', () async {
    final main = source("void main() { print('hello'); }");
    final program = '${work.path}/program';
    final label = target.label.replaceAll('_', '-');
    for (final strict in [false, true]) {
      final path = strict ? '$program-strict' : program;
      final built = await _dartc([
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
      final result = await _dartc([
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
      final built = await _dartc([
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
    late String library;
    setUp(() async {
      final name = target.system == .macos ? 'libadd.dylib' : 'libadd.so';
      library = '${work.path}/$name';
      final built = await _dartc([
        File('test/assets/add.dart').absolute.path,
        '--kind',
        'shared',
        '-o',
        library,
      ]);
      expect(built.code, 0, reason: built.errors);
    });

    test('a bundled library is found beside the moved executable', () async {
      final out = Directory('${work.path}/out')..createSync();
      final built = await _dartc([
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
      final name = library.split('/').last;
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
      final built = await _dartc([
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

  test(
    "a dependency's build hook supplies its library, and is kept",
    () async {
      final package = Directory('${work.path}/c_add');
      for (final file in Directory(
        'test/hooks/c_add',
      ).listSync(recursive: true).whereType<File>()) {
        final to = File(
          '${package.path}/${file.path.substring('test/hooks/c_add/'.length)}',
        );
        to.parent.createSync(recursive: true);
        file.copySync(to.path);
      }
      await _resolve(work, {
        'app': ('../', ['c_add']),
        'c_add': ('../c_add/', ['hooks', 'native_toolchain_c']),
      });
      final main = source('''
import 'package:c_add/c_add.dart';

void main() => print(add(2, 3));
''');
      final out = Directory('${work.path}/out')..createSync();
      final program = '${out.path}/program';
      for (final (policy, told) in [
        (Parallelism.auto, 'ran'),
        (Parallelism.auto, 'reused its last output'),
        (Parallelism.off, 'ran'),
      ]) {
        final built = await _dartc([
          main,
          '--parallel=$policy',
          '--report-assets',
          '-o',
          program,
        ], checkOptions: (options) => expect(options.parallel, policy));
        expect(built.code, 0, reason: built.errors);
        expect(built.output, startsWith('build hook of c_add: $told\n'));
      }
      final run = await Process.run(program, const []);
      expect((run.exitCode, run.stdout), (0, '5\n'), reason: '${run.stderr}');
    },
    // dartc compiles the hook and native_toolchain_c first.
    timeout: const Timeout.factor(10),
    tags: 'native',
  );

  test('DynamicLibrary.codeAsset finds the process', () async {
    final program = '${work.path}/program';
    final built = await _dartc([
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

  for (final (arguments, told) in [
    (['--only-ssa', '--kind', 'object'], 'are for executables.'),
    (['--asset', 'x'], 'Expected --asset <id>=<supply>: x'),
    (['--asset', 'x=process', '--kind', 'shared'], 'are for executables.'),
    (['--no-hooks', '--kind', 'shared'], 'are for executables.'),
  ]) {
    test('${arguments.join(' ')} is refused', () async {
      final result = await _dartc([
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
      final result = await _dartc([source(text), '--only-ssa', '-o', program]);
      expect(result.code, 1);
      expect(result.errors, contains(told));
      expect(File(program).existsSync(), isFalse);
    });
  }
}

/// Writes what pub would resolve in [workspace] for [packages], given by name
/// with their root, relative to `.dart_tool/`, and dependencies, next to the
/// packages that the tests resolve.
Future<void> _resolve(
  Directory workspace,
  Map<String, (String, List<String>)> packages,
) async {
  final resolved = (await Isolate.packageConfig)!;
  Map<String, Object?> read(Uri uri) =>
      jsonDecode(File.fromUri(uri).readAsStringSync()) as Map<String, Object?>;
  final config = read(resolved);
  final graph = read(resolved.resolve('package_graph.json'));
  File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app\n');
  final tool = Directory('${workspace.path}/.dart_tool')..createSync();
  File('${tool.path}/package_config.json').writeAsStringSync(
    jsonEncode({
      ...config,
      'packages': [
        for (final package
            in (config['packages'] as List).cast<Map<String, Object?>>())
          {
            ...package,
            'rootUri': '${resolved.resolve('${package['rootUri']}')}',
          },
        for (final MapEntry(key: name, value: (root, _)) in packages.entries)
          {
            'name': name,
            'rootUri': root,
            'packageUri': 'lib/',
            'languageVersion': '3.14',
          },
      ],
      'pubCache': '${resolved.resolve('${config['pubCache']}')}',
    }),
  );
  File('${tool.path}/package_graph.json').writeAsStringSync(
    jsonEncode({
      ...graph,
      'packages': [
        ...graph['packages'] as List,
        for (final MapEntry(key: name, value: (_, dependencies))
            in packages.entries)
          {'name': name, 'version': '1.0.0', 'dependencies': dependencies},
      ],
    }),
  );
}
