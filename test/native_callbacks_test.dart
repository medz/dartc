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
  for (final (name, bodies) in [
    ('local', {'respond'}),
    ('listener', {'onOwner'}),
    for (final name in [
      'batch',
      'isolates',
      'sequence',
      'ports',
      'handles',
      'values',
    ])
      (name, <String>{}),
    ('resources', {'exercise'}),
  ]) {
    test('native $name through SSA', () async {
      final file = File('test/callbacks/$name.dart').absolute;
      final exe = await build(
        file.path,
        options: CompileOptions(target: target, collectsAlways: true),
        contract: SsaCodeContract(
          requiredBodies: {
            for (final body in {'main', ...bodies})
              (library: file.uri.toString(), name: body),
          },
        ),
      );
      expect(await runTestProgram(exe, workingDirectory: work), (
        exitCode: 0,
        stdout: File('test/callbacks/$name.out').readAsStringSync(),
        stderr: '',
      ));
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
          contains('group.dart:4:3: Not supported yet'),
        ),
      ),
    );
  });
}
