@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/c.dart';
import 'support/compile.dart';

void main() {
  late String work;
  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('dartc-callbacks-');
    work = dir.path;
    addTearDown(() => dir.deleteSync(recursive: true));
    for (final name in ['host', 'api']) {
      // The loader of Windows completes a name without an extension.
      final library = Platform.isWindows ? '$name.dll' : name;
      await compileSharedC('test/callbacks/$name.c', '$work/$library');
    }
  });
  for (final name in [
    'local',
    'callers',
    'listener',
    'batch',
    'isolates',
    'sequence',
    'ports',
    'concurrent_ports',
    'handles',
    'typed_handles',
    'values',
    'resources',
    'shared',
    'joined',
    'zones',
  ]) {
    test('C calls $name back', () async {
      final file = File('test/callbacks/$name.dart').absolute;
      Future<String> callsBack({bool optimize = true}) async {
        final exe = await build(
          file.path,
          options: CompileOptions(
            target: target,
            collectsAlways: true,
            optimize: optimize,
          ),
        );
        await expectResult(exe, (
          exitCode: 0,
          stdout: File('test/callbacks/$name.out').readAsStringSync(),
          stderr: '',
        ), workingDirectory: work);
        return exe;
      }

      final exe = await callsBack();
      // A callback finds its isolate also in code that nothing simplified.
      if (name == 'isolates') await callsBack(optimize: false);
      if (name == 'local') {
        for (final block in [false, if (Platform.isLinux) true]) {
          final wrong = await runTestProgram(
            exe,
            arguments: ['wrong'],
            workingDirectory: work,
            environment: {if (block) 'BLOCK_SIGABRT': '1'},
          );
          // Windows has no signal for an abort, but a code.
          final code = Platform.isWindows ? 3 : 73;
          expect(wrong?.exitCode, code, reason: wrong?.stderr);
        }
      }
    });
  }

  test('a library exports what dartc:ffi marks', () async {
    final file = File('$work/exports.dart');
    Future<String> headerOf(String library) async {
      file.writeAsStringSync('''
import 'dart:ffi';
import '$library';
@Export<Int32 Function()>()
int answer() => 42;
''');
      final built = await buildLibrary(
        file.path,
        .static,
        CompileOptions(target: target),
        name: 'exports',
      );
      return built.header;
    }

    expect(await headerOf('dartc:ffi'), contains('int32_t answer(void)'));
    // It has only the name.
    File('$work/other.dart').writeAsStringSync('class const Export<T>();');
    await expectLater(
      headerOf('other.dart'),
      throwsA(
        isA<CompileFailure>().having(
          (e) => '$e',
          'what to write',
          contains('package:dartc/ffi.dart'),
        ),
      ),
    );
  });

  // Its function may run while the program runs, and then sees only fields
  // that every isolate shares. The program has none. Code that nothing reaches
  // is not built, so it needs no callback either.
  test('a callback for any thread is refused where one is made', () async {
    final file = File('$work/group.dart');
    Future<String> made(String when) {
      file.writeAsStringSync('''
import 'dart:ffi';
int twice(int n) => 2 * n;
void make() {
  NativeCallable<Int64 Function(Int64)>.isolateGroupBound(
    twice,
    exceptionalReturn: 0,
  ).close();
}
void main() {
  if ($when) make();
  print(twice(21));
}
''');
      return build(file.path);
    }

    await expectRuns(await made('false'), output: '42\n');
    await expectLater(
      made('twice(1) == 2'),
      throwsA(
        isA<CompileFailure>().having(
          (e) => '$e',
          'where',
          contains('group.dart:4:3: error: not supported yet'),
        ),
      ),
    );
  });
}
