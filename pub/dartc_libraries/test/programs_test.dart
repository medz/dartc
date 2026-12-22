import 'dart:io';

import 'package:test/test.dart';

import 'support/sdk.dart';
import 'support/programs.dart';

/// Each program checks documented contracts with asserts.
void main() {
  late final VmPrograms programs;
  setUpAll(
    () async => programs = await VmPrograms.create(openLibraries(ours: true)),
  );
  tearDownAll(() => programs.dispose());

  for (final file in Directory('test/programs').listSync().whereType<File>()) {
    test(file.uri.pathSegments.last, () async {
      final result = await programs.run(file.path);
      expect('${result.stdout}${result.stderr}', isEmpty);
      expect(result.exitCode, 0);
    });
  }
}
