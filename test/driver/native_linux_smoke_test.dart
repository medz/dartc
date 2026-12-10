@TestOn('linux')
@Tags(['native', 'smoke'])
library;

import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/native.dart' show Target;
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

void main() {
  final requested = Platform.environment.containsKey('DARTC_NATIVE_TARGET');
  final host = requested
      ? Host.all.single
      : hostTarget == Target.linuxX64
      ? Host.requireNative(Target.linuxX64)
      : null;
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
    final run = await host!.run(executable, arguments: ['hello']);
    expect(run, (code: 0, output: 'hello\n', errors: ''));
  }, skip: host?.target != Target.linuxX64);
}
