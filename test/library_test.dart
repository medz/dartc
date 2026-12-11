library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// C programs call Dart functions that `pub/` compiles into an object or a
/// static library, through the header it writes.
void main() {
  for (final (program, kind, callerSource, bodies, output) in [
    // Dart's addition wraps where C's would overflow.
    for (final kind in [LibraryKind.object, LibraryKind.static])
      ('steps', kind, 'caller', ['step', 'narrowStep'], '5 1 -2147483648\n'),
    ('bindings', LibraryKind.object, 'bindings', ['deposit'], '11 15\n'),
  ]) {
    test('C calls $program from ${kind.name} output', () async {
      final work = Directory.systemTemp.createTempSync('dartc-library-');
      addTearDown(() => work.deleteSync(recursive: true));
      final source = File('test/library/$program.dart').absolute.path;
      final library = '${work.path}/$program.${kind == .object ? 'o' : 'a'}';
      final built = await unlessUnsupported(
        buildLibrary(
          source,
          kind,
          await packagedSdk(target),
          name: library,
          options: CompileOptions(target: target),
          ssaContract: SsaObjectContract(
            requiredBodies: {
              for (final name in bodies)
                (library: Uri.file(source).toString(), name: name),
            },
          ),
        ),
      );
      if (built == null) return;
      final (:bytes, :header) = built;
      File(library).writeAsBytesSync(bytes);
      File('${work.path}/$program.h').writeAsStringSync(header);
      final caller = '${work.path}/caller';
      final cc = await Process.run('cc', [
        '-Wall',
        '-Werror',
        '-I${work.path}',
        File('test/library/$callerSource.c').absolute.path,
        library,
        '-o',
        caller,
      ]);
      expect(cc.exitCode, 0, reason: '${cc.stderr}');
      final run = await Process.run(caller, const []);
      expect((run.exitCode, run.stdout), (0, output), reason: '${run.stderr}');
    });
  }
}
