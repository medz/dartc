@TestOn('linux')
@Tags(['native'])
library;

import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/native.dart' show Target;
import 'package:test/test.dart';

import '../support/compiler.dart';

void main() {
  test('the default Linux x64 executable links and runs', () async {
    final work = writeSources({
      'main.dart': 'void main(List<String> args) => print(args.single);',
    });
    final executable = '${work.path}/program';
    final report = StringBuffer(), errors = StringBuffer();
    final status = await runCommand(
      ['${work.path}/main.dart', '--report-backend', '-o', executable],
      output: report,
      errors: errors,
      sdk: packagedSdkFor,
    );
    expect(
      (status, '$report', '$errors'),
      (0, 'backend=legacy target=linux-x64\n', ''),
    );
    final run = await Process.run(executable, ['hello']);
    expect((run.exitCode, run.stdout, run.stderr), (0, 'hello\n', ''));
  }, skip: hostTarget != Target.linuxX64);
}
