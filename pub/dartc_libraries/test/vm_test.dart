import 'dart:io';

import 'package:test/test.dart';

import 'support/vm.dart';

/// Runs each file in test/vm against our libraries on the Dart VM.
Future<void> main() async {
  final config = await openOnVm();
  tearDownAll(() => config.parent.deleteSync(recursive: true));

  final programs =
      Directory('test/vm').listSync(recursive: true).whereType<File>().toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final program in programs) {
    test(program.path, () async {
      final run = await Process.run(Platform.resolvedExecutable, [
        '--packages=${config.path}',
        '--enable-asserts',
        copyTest(config, program.path).path,
      ]);
      expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
    });
  }
}
