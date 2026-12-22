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
    final cc = await Process.run('cc', [
      '-Wall',
      '-Werror',
      '-pthread',
      '-fPIC',
      if (Platform.isMacOS) '-dynamiclib' else '-shared',
      'test/callbacks/host.c',
      '-o',
      '$work/host',
    ]);
    expect(cc.exitCode, 0, reason: cc.stderr);
  });
  for (final (name, expected, bodies) in [
    ('local', '4193\n-1\n256\n', {'respond.native0', 'main.captured.native1'}),
    ('listener', '0\n1\n13\n42\n', {'onOwner', 'main.listener.native0'}),
    ('batch', '0\n8192\n8193\n', {'main.listener.native0'}),
    (
      'sequence',
      '1\n63\n',
      {'main.start.native0', 'main.first.native1', 'main.second.native2'},
    ),
    ('resources', '1\nreleased 2048\n', {'exercise'}),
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
}
