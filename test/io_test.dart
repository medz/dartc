@Tags(['native'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// What the tests of the libraries say about `dart:io` on the Dart VM, for
/// programs that `pub/` builds alone.
void main() {
  final work = Directory.systemTemp.createTempSync('dartc-io-');
  tearDownAll(() => work.deleteSync(recursive: true));
  for (final name in [
    'directories',
    'files',
    'http',
    'processes',
    'sockets',
    'tls',
    'watching',
    'web_sockets',
    'zlib',
  ]) {
    test(name, () async {
      final source = File('pub/dartc_libraries/test/vm/io/$name.dart');
      final program = File('${work.path}/$name.dart')
        ..writeAsStringSync(
          source.readAsStringSync().replaceAll(
            'package:dartc_libraries/io/io.dart',
            'dart:io',
          ),
        );
      final result = await runTestProgram(
        await build(
          program.path,
          options: CompileOptions(target: target, checksAssertions: true),
        ),
      );
      expect(result?.exitCode, 0, reason: result?.stderr);
    });
  }
}
