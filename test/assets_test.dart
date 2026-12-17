library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('dartc-command-'));
  tearDown(() => work.deleteSync(recursive: true));

  group('code assets', () {
    late String library;
    setUp(() async {
      final name = target.system == .macos ? 'libadd.dylib' : 'libadd.so';
      library = '${work.path}/$name';
      final built = await command([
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
}
