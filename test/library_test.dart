library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// C programs call Dart functions that `pub/` compiles into an object or a
/// static library, through the header it writes.
void main() {
  for (final kind in [LibraryKind.object, LibraryKind.static]) {
    test('C calls exported functions in a ${kind.name} library', () async {
      final work = Directory.systemTemp.createTempSync('dartc-library-');
      addTearDown(() => work.deleteSync(recursive: true));
      final source = File('test/library/steps.dart').absolute.path;
      final library = '${work.path}/steps.${kind == .object ? 'o' : 'a'}';
      final built = await unlessUnsupported(
        buildLibrary(
          source,
          kind,
          await packagedSdk(target),
          name: library,
          options: CompileOptions(target: target, experimentalSsa: true),
          ssaContract: SsaObjectContract(
            requiredBodies: {
              for (final name in ['step', 'narrowStep'])
                (library: Uri.file(source).toString(), name: name),
            },
          ),
        ),
      );
      if (built == null) return;
      final (:bytes, :header) = built;
      File(library).writeAsBytesSync(bytes);
      File('${work.path}/steps.h').writeAsStringSync(header);
      final caller = '${work.path}/caller';
      final cc = await Process.run('cc', [
        '-Wall',
        '-Werror',
        '-I${work.path}',
        File('test/library/caller.c').absolute.path,
        library,
        '-o',
        caller,
      ]);
      expect(cc.exitCode, 0, reason: '${cc.stderr}');
      final run = await Process.run(caller, const []);
      // Dart's addition wraps where C's would overflow.
      expect(run.stdout, '5 1 -2147483648\n', reason: '${run.stderr}');
    });
  }
}
