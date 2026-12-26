import 'dart:io';

import 'package:test/test.dart';

import 'support/vm.dart';

/// Runs each file in pub/dartc_libraries/test/vm against our libraries on the
/// Dart VM.
/// `test/libraries_test.dart` alone runs those that need code which only the
/// compiler can build: TLS calls functions on threads that no isolate knows, as
/// Linux does for a signal, and a new process of Linux shares the stack of the
/// thread that starts it until it runs its program.
final _unbuilt = RegExp(
  '/io/(${[
    'http', 'signals', 'tls', //
    if (Platform.isLinux) ...['named_pipes', 'processes', 'sockets', 'zlib'],
  ].join('|')})',
);

Future<void> main() async {
  final alone = await openOnVm();
  final onEvents = await openOnVm(withEvents: true);
  tearDownAll(() {
    for (final config in [alone, onEvents]) {
      config.parent.deleteSync(recursive: true);
    }
  });

  final programs =
      Directory('pub/dartc_libraries/test/vm')
          .listSync(recursive: true)
          .whereType<File>()
          .map((file) => file.path.substring('pub/dartc_libraries/'.length))
          .where((path) => !path.contains(_unbuilt))
          .toList()
        ..sort();
  for (final path in programs) {
    final config = path.startsWith('test/vm/io/') ? onEvents : alone;
    test(path, () async {
      final run = await runOnVm(config, copyTest(config, path).path);
      expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
    });
  }
}
