import 'dart:io';

import 'package:test/test.dart';

import 'support/vm.dart';

/// Runs each file in test/vm against our libraries on the Dart VM. TLS calls
/// functions on threads that no isolate knows, which only the compiler can
/// build, so `test/libraries_test.dart` alone runs that.
Future<void> main() async {
  final alone = await openOnVm();
  final onEvents = await openOnVm(withEvents: true);
  tearDownAll(() {
    for (final config in [alone, onEvents]) {
      config.parent.deleteSync(recursive: true);
    }
  });

  final programs =
      Directory('test/vm')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => !file.path.contains(RegExp('/io/(http|tls)')))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final program in programs) {
    final config = program.path.startsWith('test/vm/io/') ? onEvents : alone;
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
