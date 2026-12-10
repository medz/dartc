@TestOn('mac-os')
@Tags(['smoke'])
library;

import 'package:crypto/crypto.dart';
import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

void main() {
  test('two clean directories produce the same SSA executable', () async {
    const sources = {'main.dart': "void main() => print('hello');"};
    const options = CompileOptions(experimentalSsa: true);
    final sdk = await packagedSdkFor(options);
    final hashes = <Digest>[];
    for (var repeat = 0; repeat < 2; repeat++) {
      final work = writeSources(sources);
      final binary = await buildExecutable(
        '${work.path}/main.dart',
        sdk,
        options,
        requireSsa: true,
      );
      final path = '${work.path}/program';
      writeProgram(binary.bytes, path);
      final run = await Host.native!.run(path);
      expect(run, (code: 0, output: 'hello\n', errors: ''));
      hashes.add(sha256.convert(binary.bytes));
    }
    expect(hashes.last, hashes.first);
  });
}
