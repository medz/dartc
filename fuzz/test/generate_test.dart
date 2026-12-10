import 'dart:io';

import 'package:dartc_fuzz/fuzz.dart';
import 'package:test/test.dart';

void main() {
  test(
    'generated programs run on the official dart without throwing',
    () async {
      final work = Directory.systemTemp.createTempSync('dartc-fuzz-');
      addTearDown(() => work.deleteSync(recursive: true));
      for (var seed = 0; seed < 8; seed++) {
        final program = File('${work.path}/p$seed.dart')
          ..writeAsStringSync(generate(seed));
        final run = await Process.run(Platform.resolvedExecutable, [
          'run',
          program.path,
        ]);
        expect(run.exitCode, 0, reason: '${generate(seed)}${run.stderr}');
      }
    },
  );
}
