import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('dartc-assets-'));
  tearDown(() => work.deleteSync(recursive: true));

  String source(String text) =>
      (File('${work.path}/main.dart')..writeAsStringSync(text)).path;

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

    test(
      'dyld variables cannot replace a placed library',
      () async {
        final library = await buildAsset(strict: true);
        final others = {
          for (final (name, leaf) in [
            ('same', original),
            ('suffix', r'lib add$LIB_debug.dylib'),
            ('unrelated', 'libother.dylib'),
          ])
            name:
                (File('${work.path}/$name/$leaf')
                      ..createSync(recursive: true)
                      ..writeAsBytesSync(File(library).readAsBytesSync()))
                    .path,
        };
        for (final (backend, body) in [
          ('ssa', ''),
          ('legacy', 'var s = 0; switch (s) { default: s++; }'),
        ]) {
          final program = '${work.path}/$backend/program';
          final built = await command([
            source('''
import 'dart:ffi';
@Native<Int64 Function(Int64, Int64)>(assetId: 'add')
external int add(int x, int y);
void main() { $body print(add(2, 3)); }
'''),
            '--asset',
            'add=$library',
            '--no-hooks',
            '--report-backend',
            '-o',
            program,
          ]);
          expect(built.output, startsWith('backend=$backend '));
          final root = File(program).parent.resolveSymbolicLinksSync();
          for (final (found, environment) in [
            ('unrelated', {'DYLD_LIBRARY_PATH': '${work.path}/unrelated'}),
            (
              'placed',
              {
                'DYLD_LIBRARY_PATH':
                    '@rpath:@loader_pathX:@loader_path/lib:${work.path}/same',
              },
            ),
            ('same', {'DYLD_LIBRARY_PATH': '/none:${work.path}/same'}),
            (
              'suffix',
              {
                'DYLD_LIBRARY_PATH': '@loader_path/../suffix',
                'DYLD_IMAGE_SUFFIX': '_debug',
              },
            ),
          ]) {
            final run = await Process.run(
              program,
              const [],
              environment: environment,
            );
            if (found == 'unrelated' || found == 'placed') {
              expect((run.exitCode, run.stdout, run.stderr), (0, '5\n', ''));
              continue;
            }
            expect((run.exitCode, run.stdout), (1, ''));
            final path = found == 'same'
                ? others[found]!
                : '$root/lib/../../suffix/${others[found]!.split('/').last}';
            expect(
              run.stderr,
              'Asset add: $path would replace $root/lib/$original '
              'because of a DYLD_ variable.\n',
            );
          }
        }
      },
      tags: 'native',
      skip: macos ? false : 'dyld is the macOS loader.',
    );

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
}
