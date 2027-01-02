import 'dart:io';

import 'package:test/test.dart';

import 'support/c.dart';
import 'support/compile.dart';

/// Objects and static libraries of C become part of a program.
void main() {
  if (target.system == .windows) {
    return test('Windows', () {}, skip: 'not supported yet');
  }
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('dartc-static-'));
  tearDown(() => work.deleteSync(recursive: true));

  /// What the compiler of the system makes of the C in [source].
  Future<String> objectOf(String source, {String name = 'object'}) async {
    final file = File('${work.path}/$name.c')..writeAsStringSync(source);
    await compileC(['-c', '-O2', file.path, '-o', '${work.path}/$name.o']);
    return '${work.path}/$name.o';
  }

  Future<String> libraryOf(List<String> objects, String name) async {
    final run = await Process.run('ar', [
      'rcs',
      '${work.path}/$name',
      ...objects,
    ]);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    return '${work.path}/$name';
  }

  Future<CommandResult> buildWith(String main, Map<String, String> assets) =>
      command([
        'build',
        main,
        '--no-hooks',
        '--report-assets',
        for (final MapEntry(:key, :value) in assets.entries) ...[
          '--asset',
          '$key=$value',
        ],
        ...['-o', '${work.path}/program'],
      ]);

  /// Calls `value` of the assets [ids].
  String caller([List<String> ids = const ['a']]) =>
      (File('${work.path}/main.dart')..writeAsStringSync('''
import 'dart:ffi';
${[for (final id in ids) "@Native<Int Function()>(assetId: '$id', symbol: 'value') external int $id();"].join('\n')}
void main() => print([${ids.map((id) => '$id()').join(', ')}]);
'''))
          .path;

  Future<void> refuses(
    String source,
    String told, {
    Map<String, String> more = const {},
  }) async {
    final object = await objectOf(source);
    final built = await buildWith(caller(), {'a': object, ...more});
    expect(built.code, 1);
    expect(built.errors, contains(told));
    expect(File('${work.path}/program').existsSync(), isFalse);
  }

  group('static libraries', () {
    for (final level in ['-O0', '-O2']) {
      test('a program has all that it uses of one, with $level', () async {
        final objects = <String>[];
        for (final name in ['library', 'other']) {
          final object = '${work.path}/$name.o';
          await compileC(['-c', level, 'test/static/$name.c', '-o', object]);
          objects.add(object);
        }
        final library = await libraryOf(objects, 'libstatic.a');
        final built = await buildWith('test/static/program.dart', {
          'library': library,
        });
        expect(
          (built.code, built.output),
          (0, 'library: linked into the program, from $library\n'),
        );
        expect(
          built.errors,
          target.system == .linux ? startsWith('$library:1:1: note: ') : '',
        );
        [library, ...objects].map(File.new).forEach((f) => f.deleteSync());
        final run = await runTestProgram('${work.path}/program');
        expect(run, (
          exitCode: 0,
          stdout: '''
[14, 49, 48]
70
[11, 14, 7]
zero one two three four five six many
[16, 66, 4, 1, 4, 1026, 1, -1]
7905747460161236407
[1, 1, 2, 1]
[1, 1.4142135623730951]
16
[[true, true, true, true], 1]
six
''',
          stderr: 'six\n',
        ));
        expect(Directory('${work.path}/lib').existsSync(), isFalse);
      }, tags: 'native');
    }

    test('each keeps its own names, and may use those of others', () async {
      final first = await objectOf(
        'int next(void); int helper(void) { return 1; }'
        'int value(void) { return helper() + next(); }',
        name: 'first',
      );
      final second = await objectOf(
        'int helper(void) { return 10; } int next(void) { return 100; }'
        'int value(void) { return helper(); }',
        name: 'second',
      );
      final built = await buildWith(caller(['a', 'b']), {
        'a': first,
        'b': second,
      });
      expect(built.code, 0, reason: built.errors);
      await expectRuns('${work.path}/program', output: '[101, 10]\n');
    }, tags: 'native');

    test('one that nothing uses can be anything', () async {
      final used = await objectOf(
        'int getpid(void); int value(void) { return getpid() > 0; }',
      );
      final other = await objectOf(
        'int getpid(void); int x; __attribute__((constructor)) '
        'static void f(void) { x = getpid(); }',
        name: 'other',
      );
      final built = await buildWith(caller(), {'a': used, 'b': other});
      expect(built.code, 0, reason: built.errors);
      expect(built.output, contains('b: not referenced, left out'));
      await expectRuns('${work.path}/program', output: '[1]\n');
    }, tags: 'native');

    test(
      'all names of a variable of the system mean the same',
      () async {
        final source = File('${work.path}/names.c')
          ..writeAsStringSync(
            '#include <stdlib.h>\nextern char **environ, **__environ; '
            'extern const char *argp_program_version; '
            'int value(void) { setenv("DARTC_NAMES", "1", 1); '
            'return environ == __environ && environ != 0 && '
            '!argp_program_version; }',
          );
        // Not for a shared library, GCC builds the address of each into x64 code.
        final object = '${work.path}/names.o';
        final run = await Process.run('cc', [
          ...['-c', '-O2', '-fPIE', source.path, '-o', object],
        ]);
        expect(run.exitCode, 0, reason: '${run.stderr}');
        final built = await buildWith(caller(), {'a': object});
        expect(built.code, 0, reason: built.errors);
        await expectRuns('${work.path}/program', output: '[1]\n');
      },
      tags: 'native',
      skip: Platform.isLinux ? false : 'glibc has them.',
    );

    test(
      'what the system may lack works on all threads',
      () async {
        final object = await objectOf(
          'extern int *__errno_location(void) __attribute__((weak)); '
          'int value(void) { int *at = __errno_location ? '
          '__errno_location() : 0; if (at) *at = 7; return at ? *at : 0; }',
        );
        final main = File('${work.path}/main.dart')
          ..writeAsStringSync('''
import 'dart:ffi';
import 'dart:isolate';
@Native<Int Function()>(assetId: 'a', symbol: 'value') external int value();
void main() async => print([value(), await Isolate.run(() => value())]);
''');
        final built = await buildWith(main.path, {'a': object});
        expect(built.code, 0, reason: built.errors);
        await expectRuns('${work.path}/program', output: '[7, 7]\n');
      },
      tags: 'native',
      skip: Platform.isLinux ? false : 'Only Linux has threads without libc.',
    );

    test('a variable that two objects declare keeps what each needs', () async {
      Future<CommandResult> build(String first, String second) async {
        final objects = <String>[];
        for (final (name, source) in [('first', first), ('second', second)]) {
          final file = File('${work.path}/$name.c')..writeAsStringSync(source);
          final object = '${work.path}/$name.o';
          await compileC(['-c', '-fcommon', file.path, '-o', object]);
          objects.add(object);
        }
        return buildWith(caller(), {'a': await libraryOf(objects, 'lib.a')});
      }

      const other = 'int other(void) { return ++x; }';
      const use = 'int other(void); int value(void) { return other() + x; }';
      expect((await build('int x; $use', 'int x; $other')).code, 0);
      await expectRuns('${work.path}/program', output: '[2]\n');
      for (final (first, second) in [
        ('__attribute__((weak)) int x = 7; $use', 'int x; $other'),
        ('int x; $use', 'int x[9]; int other(void) { return ++x[8]; }'),
        ('int x; $use', '__attribute__((aligned(64))) int x; $other'),
      ]) {
        final built = await build(first, second);
        expect(built.code, 1);
        expect(
          built.errors,
          contains(
            'not supported yet: second.o in lib.a replaces x of first.o',
          ),
        );
      }
    }, tags: 'native');

    test('what several could mean is refused', () async {
      const other = 'int next(void) { return 1; }';
      await refuses(
        'int next(void); int value(void) { return next(); }',
        'object.o needs next, which both b.o and c.o define.',
        more: {
          'b': await objectOf(other, name: 'b'),
          'c': await objectOf(other, name: 'c'),
        },
      );
    }, tags: 'native');

    test('a name that the library lacks is told at its use', () async {
      await refuses(
        'int other(void) { return 1; }',
        "main.dart:3:23: error: object.o has no 'value'",
      );
    }, tags: 'native');

    test('what would not work is refused', () async {
      await refuses(
        'int getpid(void); static int x; __attribute__((constructor)) '
            'static void f(void) { x = getpid(); } '
            'int value(void) { return x; }',
        'not supported yet: functions that run by themselves, in object.o.',
      );
      await refuses(
        '__thread int x = 5; int value(void) { return x; }',
        'not supported yet: thread-local variables in object.o.',
      );
      await refuses(
        '#include <stdlib.h>\n#include <stdio.h>\n'
            'static void f(void) { puts("end"); } '
            'int value(void) { return atexit(f); }',
        'not supported yet: atexit, which object.o uses.',
      );
    }, tags: 'native');

    test('code for another processor is refused', () async {
      final object = await objectOf('int value(void) { return 1; }');
      final other = target.architecture == .arm64 ? 'x64' : 'arm64';
      final built = await command([
        ...['build', caller(), '--target', '${target.system.label}-$other'],
        ...['--asset', 'a=$object', '-o', '${work.path}/program'],
      ]);
      expect(built.code, 1);
      expect(built.errors, 'Asset a: object.o is for another machine.\n');
    }, tags: 'native');

    test('one that is cut off is refused', () async {
      final object = File(await objectOf('int value(void) { return 1; }'));
      final bytes = object.readAsBytesSync();
      object.writeAsBytesSync(bytes.sublist(0, 200));
      final built = await buildWith(caller(), {'a': object.path});
      expect(built.code, 1);
      expect(built.errors, 'Asset a: the file is damaged.\n');
    }, tags: 'native');
  });
}
