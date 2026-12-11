library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

typedef _Result = ({int code, String output, String errors});

/// Runs the `dartc` command with [arguments].
Future<_Result> _dartc(List<String> arguments) async {
  final output = StringBuffer(), errors = StringBuffer();
  final code = await runCommand(
    arguments,
    output: output,
    errors: errors,
    sdk: packagedSdkFor,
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

  test('a command that cannot be understood is refused', () async {
    final result = await _dartc([source('void main() {}'), '--kind', 'x']);
    expect(result.code, 64);
    expect(result.errors, isNotEmpty);
  });

  test('pub/ builds a program, the same bytes each time', () async {
    final main = source("void main() { print('hello'); }");
    final program = '${work.path}/program';
    final arguments = [main, '--require-ssa', '--report-backend'];
    final built = await _dartc([...arguments, '-o', program]);
    if (built.errors.contains('Not supported yet: ')) {
      return markTestSkipped(built.errors);
    }
    final label = target.label.replaceAll('_', '-');
    expect(built, (code: 0, output: 'backend=ssa target=$label\n', errors: ''));
    final run = await Process.run(program, const []);
    expect((run.exitCode, run.stdout), (0, 'hello\n'));
    await _dartc([...arguments, '-o', '$program-again']);
    expect(
      File('$program-again').readAsBytesSync(),
      File(program).readAsBytesSync(),
    );
  });

  for (final (options, backends) in [
    (const <String>[], ['legacy', 'mixed']),
    (['--no-ssa'], ['legacy']),
  ]) {
    test('${options.isEmpty ? 'by default' : options.single}, the existing '
        'compiler builds what pub/ does not support yet, into a directory '
        'it makes', () async {
      final program = '${work.path}/missing/program';
      final built = await _dartc([
        source(
          'void main() { var s = 0; for (var i = 0; i < 3; i++) s += i; }',
        ),
        ...options,
        '--report-backend',
        '--target',
        'macos-arm64',
        '-o',
        program,
      ]);
      expect(built.code, 0, reason: built.errors);
      final backend = RegExp(r'^backend=(\w+) ').firstMatch(built.output)?[1];
      expect(backend, isIn(backends));
      expect(File(program).existsSync(), isTrue);
    });
  }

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
    });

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
  });

  for (final (arguments, told) in [
    (['--asset', 'x'], 'Expected --asset <id>=<supply>: x'),
    (['--asset', 'x=process', '--kind', 'shared'], 'are for executables.'),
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
      'void main() { var s = 0; for (var i = 0; i < 3; i++) s += i; }',
      'main.dart:1:26: Not supported yet: `for (var i = 0; i < 3; i++) s += i;`',
    ),
  ]) {
    test('$name is reported at its position, and nothing written', () async {
      final program = '${work.path}/program';
      final result = await _dartc([
        source(text),
        '--require-ssa',
        '--target',
        'macos-arm64',
        '-o',
        program,
      ]);
      expect(result.code, 1);
      expect(result.errors, contains(told));
      expect(File(program).existsSync(), isFalse);
    });
  }
}
