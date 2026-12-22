@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  late String work;
  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('dartc-callbacks-');
    work = dir.path;
    addTearDown(() => dir.deleteSync(recursive: true));
    for (final name in ['host', 'api']) {
      final cc = await Process.run('cc', [
        '-Wall',
        '-Werror',
        '-pthread',
        '-fPIC',
        if (Platform.isMacOS) '-dynamiclib' else '-shared',
        'test/callbacks/$name.c',
        '-o',
        '$work/$name',
      ]);
      expect(cc.exitCode, 0, reason: cc.stderr);
    }
  });
  for (final (name, expected, bodies) in [
    ('local', '4193\n-1\n256\n', {'respond'}),
    ('listener', '0\n1\n13\n42\n', {'onOwner'}),
    ('batch', '0\n8192\n8193\n', <String>{}),
    (
      'isolates',
      '42\n${[for (var n = 1; n <= 8; n++) '[true, true, ${99 * n + 101}]\n'].join()}'
          '0\n',
      <String>{},
    ),
    ('sequence', '1\n63\n', <String>{}),
    (
      'ports',
      '2\ntrue\n[null, true, -3, -9223372036854775808, 0.5, h\u00e9]\ntrue\n'
          '[[1, 65535], [7, 8, 9], true]\n5\ntrue\n[1, 0, 0]\n',
      <String>{},
    ),
    (
      'handles',
      '2041\n[true, true, true, true, true, true]\n[true, false]\nnull\n255\n'
          'given\n[8, 2, kept!]\n[(a, 1), FormatException: 5]\n1240.0\n'
          '[true, 0]\n[false, 11]\ntrue\n[true, false, [1, b]]\n-7\nfalse\n'
          '[1, 2, 2]\n[true, 6]\n',
      <String>{},
    ),
    (
      'values',
      '[5, 4, 3, 1, -1]\n5\n5.0\n3.75\n20100\n1.5 0.25 -3\n'
          '-3.0 -1.75 0\n150\n0\n2811562.5 1092 1000 67477500\n',
      <String>{},
    ),
    ('resources', '2\nreleased 3072\n', {'exercise'}),
  ]) {
    test('native $name through SSA', () async {
      final file = File('test/callbacks/$name.dart').absolute;
      final exe = await build(
        file.path,
        options: CompileOptions(target: target, collectsAlways: true),
        contract: SsaExecutableContract(
          requiredBodies: {
            for (final body in {'main', ...bodies})
              (library: file.uri.toString(), name: body),
          },
        ),
      );
      expect(await runTestProgram(exe, workingDirectory: work), (
        exitCode: 0,
        stdout: expected,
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
          expect(wrong?.exitCode, 73, reason: wrong?.stderr);
        }
      }
    });
  }

  // Its function may run while the program runs, and then sees only fields
  // that every isolate shares. The program has none.
  test('a callback for any thread is refused', () async {
    final file = File('$work/group.dart')
      ..writeAsStringSync('''
import 'dart:ffi';
int twice(int n) => 2 * n;
void main() {
  NativeCallable<Int64 Function(Int64)>.isolateGroupBound(
    twice,
    exceptionalReturn: 0,
  ).close();
}
''');
    await expectLater(
      build(file.path),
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
