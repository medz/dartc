@TestOn('windows')
@Timeout(Duration(minutes: 6))
library;

import 'dart:io';

import 'package:dartc_command/dartc_command.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

import 'support/c.dart';
import 'support/compile.dart' show runTestProgram;
import 'support/parallel_outputs.dart';

/// The suites of the other hosts that need no other tests here run on Windows
/// too. What follows are those that watch threads and link C, with what this
/// host has for them.
void main() {
  final checkout = Directory.current.uri;
  final libraries = StandardLibraries.read(checkout);

  _parallel(checkout, libraries);
  _libraries(checkout, libraries);
  _assets(checkout, libraries);
}

/// Programs that share independent work with helpers print the same as others.
void _parallel(Uri checkout, StandardLibraries libraries) {
  const n = '24000000';
  for (final (program, runs) in [
    (
      'loops',
      [
        ([n, '24000001'], sum),
        ([n, 'then', '24000001'], '1910840427'),
        ([n, 'tails', '1000000'], '3634911744'),
      ],
    ),
    (
      'contexts',
      [
        for (final MapEntry(:key, :value) in contextOutputs.entries)
          ([key, n], value.join('\n')),
      ],
    ),
    (
      'services',
      [
        for (final MapEntry(:key, :value) in serviceOutputs.entries)
          ([key, n], value),
      ],
    ),
    (
      'isolates',
      [
        ([n], sum),
        ([n, 'many'], '{$sum}'),
        ([n, 'exhausted'], sum),
      ],
    ),
  ]) {
    test('parallel $program', () async {
      final executable = await _build(
        libraries,
        checkout.resolve('test/parallel/$program.dart').toFilePath(),
        const ['--parallel'],
      );
      for (final (arguments, expected) in runs) {
        final run = (await runTestProgram(executable, arguments: arguments))!;
        expect(
          (run.exitCode, run.stdout),
          (0, '$expected\n'),
          reason: run.stderr,
        );
      }
    });
  }
}

/// C programs call libraries of every kind, by the names in the import library
/// if they are shared.
void _libraries(Uri checkout, StandardLibraries libraries) {
  final sources = Directory.fromUri(checkout.resolve('test/library/')).path;
  for (final (program, caller) in [
    ('steps', 'caller'),
    ('bindings', 'bindings'),
    ('pairs', 'threads'),
    ('reentry', 'reentry'),
    ('numbers', 'numbers'),
    ('throws', 'throws'),
    ('features', 'features'),
  ]) {
    for (final (kind, extension) in [
      ('object', 'obj'),
      ('static', 'lib'),
      ('shared', 'dll'),
    ]) {
      test('C calls $program from $kind output', () async {
        final work = Directory.systemTemp.createTempSync('dartc-library-');
        addTearDown(() => work.deleteSync(recursive: true));
        final output = '${work.path}\\$program.$extension';
        await _dartc(libraries, [
          ...['$sources$program.dart', '-o', output, '--kind', kind],
          ...['--header', '${work.path}\\$program.h'],
        ]);
        final linked = kind == 'object' ? output : '${work.path}\\$program.lib';
        final executable = '${work.path}\\caller.exe';
        await compileC([
          ...['-iquote', work.path, '$sources$caller.c', linked],
          ...['-o', executable],
        ]);
        final run = await Process.run(executable, const []);
        expect(
          (run.exitCode, '${run.stdout}'.replaceAll('\r\n', '\n')),
          (0, File('$sources$program.out').readAsStringSync()),
          reason: '${run.stderr}',
        );
      });
    }
  }
}

/// A bundled library is found from the place of the program.
void _assets(Uri checkout, StandardLibraries libraries) {
  test('a bundled library moves with its program', () async {
    final work = Directory.systemTemp.createTempSync('dartc-assets-');
    addTearDown(() => work.deleteSync(recursive: true));
    final library = '${work.path}\\add.dll';
    final source = checkout.resolve('test/assets/add.dart').toFilePath();
    await _dartc(libraries, [source, '-o', library, '--kind', 'shared']);
    final main = File('${work.path}\\main.dart')
      ..writeAsStringSync("""
import 'dart:ffi';
@Native<Int64 Function(Int64, Int64)>(assetId: 'image')
external int add(int x, int y);
void main() => print(add(2, 3));
""");
    final out = Directory('${work.path}\\out')..createSync();
    await _dartc(libraries, [
      ...[main.path, '--asset', 'image=$library', '--no-hooks'],
      ...['-o', '${out.path}\\program.exe'],
    ]);
    File(library).deleteSync();
    final moved = out.renameSync('${work.path}\\a place').path;
    final program = '$moved\\program.exe';
    expect(await runTestProgram(program), (
      exitCode: 0,
      stdout: '5\n',
      stderr: '',
    ));
    File('$moved\\lib\\add.dll').deleteSync();
    final missing = (await runTestProgram(program))!;
    expect(missing.exitCode, isNot(0));
    expect(missing.stdout, isEmpty);
    expect(missing.stderr, contains("Couldn't load asset image, "));
  });
}

/// Gives the executable of the program at [path].
Future<String> _build(
  StandardLibraries libraries,
  String path,
  List<String> options,
) async {
  final work = Directory.systemTemp.createTempSync('dartc-windows-');
  addTearDown(() => work.deleteSync(recursive: true));
  final executable = '${work.path}\\program.exe';
  await _dartc(libraries, [path, ...options, '-o', executable]);
  return executable;
}

Future<void> _dartc(StandardLibraries libraries, List<String> arguments) async {
  final told = StringBuffer();
  final code = await runCommand(
    arguments,
    libraries,
    output: told,
    errors: told,
  );
  expect(code, 0, reason: '$told');
}
