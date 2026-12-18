@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// C programs call Dart functions that `pub/` compiles into an object or a
/// static library, through the header it writes.
void main() {
  final plain = CompileOptions(target: target);
  for (final (program, kind, options, callerSource, bodies, mixed, output) in [
    // Dart's addition wraps where C's would overflow. Each list_sum call
    // allocates its own list, in both MIR modes and collecting always.
    for (final kind in [LibraryKind.object, LibraryKind.static])
      for (final options in [
        plain,
        CompileOptions(target: target, optimizations: {}),
        CompileOptions(target: target, collectsAlways: true),
      ])
        (
          'steps',
          kind,
          options,
          'caller',
          ['step', 'narrowStep', 'listSum', 'listSums'],
          false,
          '5 1 -2147483648 1333333000 10201\n',
        ),
    // A straight-line entry that allocates still takes turns with the heap.
    for (final options in [
      plain,
      CompileOptions(target: target, optimizations: {}),
    ])
      (
        'pairs',
        LibraryKind.object,
        options,
        'threads',
        ['pairSum'],
        false,
        '40000000000\n',
      ),
    (
      'bindings',
      LibraryKind.object,
      plain,
      'bindings',
      ['deposit'],
      false,
      '11 15\n',
    ),
    // The native entry resumes a generic callback and catches its throw.
    ('features', LibraryKind.static, plain, 'features', ['step'], true, '13\n'),
  ]) {
    final mode = options.optimizations.isEmpty
        ? ' without MIR optimization'
        : options.collectsAlways
        ? ' collecting always'
        : '';
    test('C calls $program from ${kind.name} output$mode', () async {
      final work = Directory.systemTemp.createTempSync('dartc-library-');
      addTearDown(() => work.deleteSync(recursive: true));
      final source = File('test/library/$program.dart').absolute.path;
      final library = '${work.path}/$program.${kind == .object ? 'o' : 'a'}';
      final (:bytes, :header) = await buildLibrary(
        source,
        kind,
        await packagedSdk(target),
        name: library,
        options: options,
        ssaContract: SsaObjectContract(
          allowsLegacy: mixed,
          requiredBodies: {
            for (final name in bodies)
              (library: Uri.file(source).toString(), name: name),
          },
        ),
      );
      File(library).writeAsBytesSync(bytes);
      File('${work.path}/$program.h').writeAsStringSync(header);
      final caller = '${work.path}/caller';
      final cc = await Process.run('cc', [
        '-Wall',
        '-Werror',
        // The generated "features.h" must not hide glibc's <features.h>.
        '-iquote',
        work.path,
        File('test/library/$callerSource.c').absolute.path,
        library,
        if (mixed) '-lm',
        '-pthread',
        '-o',
        caller,
      ]);
      expect(cc.exitCode, 0, reason: '${cc.stderr}');
      final run = await Process.run(caller, const []);
      expect((run.exitCode, run.stdout), (0, output), reason: '${run.stderr}');
    });
  }

  test('a command does the same list work as the C caller', () async {
    final work = Directory.systemTemp.createTempSync('dartc-library-');
    addTearDown(() => work.deleteSync(recursive: true));
    final executable = '${work.path}/sums';
    for (final strict in [false, true]) {
      final result = await command([
        'test/library/sums.dart',
        if (strict) '--only-ssa',
        '--report-backend',
        '-o',
        executable,
      ]);
      expect(result, (
        code: 0,
        output: 'backend=ssa target=${target.label.replaceAll('_', '-')}\n',
        errors: '',
      ));
      final run = await Process.run(executable, const []);
      expect((run.exitCode, run.stdout), (0, '1333333000\n'));
    }
  });
}
