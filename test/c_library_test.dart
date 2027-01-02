@Tags(['native'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/c.dart';
import 'support/compile.dart';

const _excluded =
    'needs the C library of the system, which --no-libc excludes; '
    'link a static library with --asset instead';

/// Programs for Linux have the C library of the system only if they ask for
/// something of it.
void main() {
  if (!Platform.isLinux) return;
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('dartc-libc-'));
  tearDown(() => work.deleteSync(recursive: true));

  String source(String text) =>
      (File('${work.path}/main.dart')..writeAsStringSync(text)).path;

  Future<CommandResult> buildOf(
    String source, [
    List<String> options = const ['--no-libc'],
  ]) => command([
    ...['build', source, ...options],
    if (!options.contains('--emit')) '--no-hooks',
    ...['-o', '${work.path}/program'],
  ]);

  Future<String> headers() async {
    final run = await Process.run(
      'readelf',
      ['-Wld', '${work.path}/program'],
      environment: {'LC_ALL': 'C'},
    );
    expect(run.exitCode, 0, reason: '${run.stderr}');
    return run.stdout as String;
  }

  Future<void> standsAlone(String source) async {
    expect(await buildOf(source), (code: 0, output: '', errors: ''));
    final told = await headers();
    expect(told, contains('Program Headers'));
    expect(told, isNot(contains('INTERP')));
    expect(told, isNot(contains('NEEDED')));
  }

  /// A program that starts with the declaration of `getpid`.
  String calling(String body, [String more = '']) => source('''
import 'dart:ffi';
@Native<Int Function()>()
external int getpid();
$more
void main() { $body }
''');

  const ordinary = {
    'prints': "void main() => print('hello');",
    'starts an isolate':
        "import 'dart:isolate'; Future<void> main() async => "
        'print(await Isolate.run(() => 5));',
    'uses files and processes':
        "import 'dart:io'; Future<void> main() async { "
        "File('a').writeAsStringSync(Platform.environment['A'] ?? ''); "
        "print((await Process.run('true', [])).exitCode); }",
    'asks servers':
        "import 'dart:io'; Future<void> main() async { "
        "final asked = await HttpClient().getUrl(Uri.parse('https://a.b')); "
        'print((await asked.close()).statusCode); }',
  };
  for (final MapEntry(:key, :value) in ordinary.entries) {
    test('a program that $key needs no file of the system', () async {
      await standsAlone(source(value));
    });
  }

  test('a program that only needs memory of C has its own', () async {
    await standsAlone('test/assets/memory.dart');
    const output = '0\n[0, 0, 0, 0]\n[true, true, true]\n[true, false]\n';
    await expectRuns('${work.path}/program', output: output);
  });

  test('a program says what needs the C library', () async {
    final main = calling(
      'print(getpid() > 0 && labs(-5) == 5 && malloc(1) != nullptr);',
      '@Native<Long Function(Long)>()\nexternal int labs(int x);\n'
          '@Native<Pointer<Void> Function(Size)>()\n'
          'external Pointer<Void> malloc(int bytes);',
    );
    final file = File(main).resolveSymbolicLinksSync();
    expect(await buildOf(main, []), (
      code: 0,
      output: '',
      errors:
          '$file:3:14: note: the program needs the C library of the system '
          'for getpid, labs\n',
    ));
    expect(await headers(), contains('[libc.so.6]'));
    await expectRuns('${work.path}/program', output: 'true\n');
    final told = await buildOf(main, ['--diagnostics', 'json']);
    expect(told.code, 0);
    expect(const LineSplitter().convert(told.errors).map(jsonDecode), [
      for (final (line, name) in [(3, 'getpid'), (5, 'labs')])
        {
          'severity': 'note',
          'path': file,
          'line': line,
          'column': 14,
          'message': '$name needs the C library of the system',
        },
    ]);
    final run = await command(['run', '--no-hooks', main]);
    expect((run.code, run.errors), (0, ''));
  });

  test('--no-libc excludes functions without a library', () async {
    final main = calling('getpid();');
    final file = File(main).resolveSymbolicLinksSync();
    final excluded = (
      code: 1,
      output: '',
      errors: '$file:3:14: error: getpid $_excluded\n',
    );
    expect(await buildOf(main), excluded);
    expect(
      await buildOf(main, ['--no-libc', '--asset', 'a=process']),
      excluded,
    );
    expect(File('${work.path}/program').existsSync(), isFalse);
  });

  test('--no-libc ignores what the program never calls', () async {
    await standsAlone(calling("if (1 > 2) getpid(); print('a');"));
  });

  test('--no-libc excludes what loads libraries', () async {
    for (final (made, more) in [
      ("DynamicLibrary.open('libm.so.6')", ''),
      ('DynamicLibrary.process()', ''),
      ("DynamicLibrary.codeAsset('a')", ''),
      ('open[0]()', 'final open = [DynamicLibrary.process];'),
    ]) {
      final built = await buildOf(calling('print($made);', more));
      expect(built.code, 1, reason: made);
      expect(built.errors, contains(': error: DynamicLibrary $_excluded'));
    }
    final object = File('${work.path}/add.c')
      ..writeAsStringSync('int getpid(void) { return 7; }');
    final library = '${work.path}/libadd.so';
    await compileSharedC(object.path, library);
    final main = calling('print(getpid());');
    final id = 'file://${File(main).resolveSymbolicLinksSync()}';
    final asset = ['--asset', '$id=$library'];
    final built = await buildOf(main, ['--no-libc', ...asset]);
    expect(built.errors, contains(':3:14: error: getpid $_excluded'));
    expect(await buildOf(main, asset), (code: 0, output: '', errors: ''));
  });

  test('static code of C can need the C library', () async {
    final code = File('${work.path}/value.c')
      ..writeAsStringSync(
        'long labs(long x); int printf(const char *, ...);'
        'int plain(void) { return 7; }'
        'int asking(long x) { return printf("%ld", labs(x)); }',
      );
    final object = '${work.path}/value.o';
    await compileC([
      ...['-c', '-O0', '-fno-builtin', '-ffunction-sections'],
      ...[code.path, '-o', object],
    ]);
    String using(String call) => source('''
import 'dart:ffi';
@Native<Int Function()>(assetId: 'value') external int plain();
@Native<Int Function(Long)>(assetId: 'value') external int asking(int x);
void main() => print($call);
''');
    final asset = ['--asset', 'value=$object'];
    expect(await buildOf(using('plain()'), ['--no-libc', ...asset]), (
      code: 0,
      output: '',
      errors: '',
    ));
    expect(await headers(), isNot(contains('NEEDED')));
    final asking = using('asking(-5)');
    final built = await buildOf(asking, asset);
    expect(built.code, 0);
    expect(
      built.errors,
      '$object:1:1: note: the program needs the C library of the system for '
      'labs, printf\n',
    );
    final refused = await buildOf(asking, ['--no-libc', ...asset]);
    expect(refused.code, 1);
    expect(refused.errors, contains('$object:1:1: error: labs $_excluded'));
    expect(refused.errors, endsWith('2 errors\n'));
  });

  test('--no-libc is for libraries too', () async {
    const shared = ['--no-libc', '--emit', 'shared'];
    expect(await buildOf('test/library/steps.dart', shared), (
      code: 0,
      output: '',
      errors: '',
    ));
    final isolates = await buildOf('test/library/isolates.dart', [
      ...shared,
      '--isolate-per-thread',
    ]);
    expect(isolates.code, 1);
    expect(
      isolates.errors,
      contains(
        'isolates.dart:1:1: error: the library needs the C library of the '
        'system, which --no-libc excludes, for ',
      ),
    );
    final memory = await buildOf('test/library/memory.dart', shared);
    expect(memory.code, 1);
    expect(memory.errors, contains(':6:24: error: malloc $_excluded'));
  });

  test('a host can free the memory that a library gives it', () async {
    for (final kind in LibraryKind.values) {
      final linked = await buildForC(
        'test/library/memory.dart',
        kind,
        directory: work.path,
        options: CompileOptions(target: target),
      );
      final program = '${work.path}/host-${kind.name}';
      await compileC([
        '-I${work.path}',
        'test/library/memory.c',
        linked,
        '-o',
        program,
      ]);
      await expectRuns(program, environment: {'LD_LIBRARY_PATH': work.path});
    }
  });
}
