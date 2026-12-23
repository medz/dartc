@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/c.dart';
import 'support/compile.dart';

/// C programs call Dart functions that `pub/` compiles into an object, a
/// static library or a shared library, through the header it writes.
void main() {
  final plain = CompileOptions(target: target);
  for (final (program, kind, options, callerSource, bodies) in [
    // Dart's addition wraps where C's would overflow. Each list_sum call
    // allocates its own list, in both MIR modes and collecting always.
    for (final kind in LibraryKind.values)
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
          [
            'step',
            'callStep',
            'directSum',
            'recordSum',
            'narrowStep',
            'listSum',
            'listSums',
          ],
        ),
    // A straight-line entry that allocates still takes turns with the heap.
    for (final kind in [LibraryKind.object, LibraryKind.shared])
      for (final options in [
        plain,
        CompileOptions(target: target, optimizations: {}),
      ])
        ('pairs', kind, options, 'threads', ['pairSum']),
    for (final kind in LibraryKind.values)
      for (final options in [
        plain,
        CompileOptions(target: target, collectsAlways: true),
      ])
        ('reentry', kind, options, 'reentry', ['outer', 'inner', 'sum']),
    for (final kind in LibraryKind.values)
      for (final options in [
        plain,
        CompileOptions(target: target, collectsAlways: true),
      ])
        ('callbacks', kind, options, 'callbacks', ['arrange', 'gather']),
    ('bindings', LibraryKind.object, plain, 'bindings', ['deposit']),
    for (final kind in LibraryKind.values)
      (
        'numbers',
        kind,
        plain,
        'numbers',
        [
          'sine',
          'cosine',
          'tangent',
          'arcSine',
          'arcCosine',
          'arcTangent',
          'angle',
          'exponential',
          'logarithm',
          'power',
          'residue',
          'modulo',
          'signedInterval',
          'wrappedInterval',
          'root',
        ],
      ),
    for (final options in [
      plain,
      CompileOptions(target: target, collectsAlways: true),
    ])
      ('throws', LibraryKind.shared, options, 'throws', ['settled']),
    // The process ends as the host decides, at the end of its own stack.
    for (final kind in LibraryKind.values)
      ('depth', kind, plain, 'depth', ['depth']),
    // The native entry resumes a generic callback and catches its throw.
    for (final kind in [LibraryKind.static, LibraryKind.shared])
      ('features', kind, plain, 'features', ['evaluate']),
  ]) {
    final mode = options.optimizations.isEmpty
        ? ' without MIR optimization'
        : options.collectsAlways
        ? ' collecting always'
        : '';
    test('C calls $program from ${kind.name} output$mode', () async {
      final work = Directory.systemTemp.createTempSync('dartc-library-');
      addTearDown(() => work.deleteSync(recursive: true));
      final linked = await buildForC(
        File('test/library/$program.dart').absolute.path,
        kind,
        directory: work.path,
        options: options,
        bodies: bodies,
      );
      final caller = '${work.path}/caller.exe';
      await compileC([
        // The generated "features.h" must not hide glibc's <features.h>.
        ...['-iquote', work.path],
        ...['test/library/$callerSource.c', linked, '-o', caller],
        if (kind == .shared && !Platform.isWindows) '-Wl,-rpath,${work.path}',
      ]);
      await expectRuns(
        caller,
        output: File('test/library/$program.out').readAsStringSync(),
      );
    });
  }

  test('a command does the same list work as the C caller', () async {
    final work = Directory.systemTemp.createTempSync('dartc-library-');
    addTearDown(() => work.deleteSync(recursive: true));
    final executable = '${work.path}/sums.exe';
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
      await expectRuns(executable, output: '1333333000\n');
    }
  });

  test('powers preserve the result kind through numeric operators', () async {
    final work = Directory.systemTemp.createTempSync('dartc-numbers-');
    addTearDown(() => work.deleteSync(recursive: true));
    final executable = '${work.path}/calculation.exe';
    for (final strict in [false, true]) {
      final result = await command([
        'test/library/calculation.dart',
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
      for (final (count, output) in [
        (
          0,
          'Infinity\n0\n1.0\n0.0\n0.0\n-0.0\n0.0\n0.0\n0.0\n1.0\n0.0\ntrue\nfalse\n',
        ),
        (
          4,
          '16\n4096\n16.0\n1.0\n0.5\n-8.0\n8.0\n0.5\n2.0\n1.0\n9.0\nfalse\ntrue\n',
        ),
      ]) {
        expect(
          await runTestProgram(executable, arguments: List.filled(count, 'x')),
          (exitCode: 0, stdout: output, stderr: ''),
        );
      }
    }
  });

  test('a command builds a shared library a C host loads', () async {
    final work = Directory.systemTemp.createTempSync('dartc-library-');
    addTearDown(() => work.deleteSync(recursive: true));
    final library = '${work.path}/steps.${LibraryKind.shared.extension}';
    final loader = '${work.path}/loader.exe';
    await compileC(['test/library/loader.c', '-o', loader]);
    const loaded = (exitCode: 0, stdout: '5 1333333000\n', stderr: '');
    for (final strict in [false, true]) {
      final result = await command([
        'test/library/steps.dart',
        '--kind',
        'shared',
        if (strict) '--only-ssa',
        '--report-backend',
        '-o',
        library,
      ]);
      expect(result, (
        code: 0,
        output: 'backend=ssa target=${target.label.replaceAll('_', '-')}\n',
        errors: '',
      ));
      expect(await runTestProgram(loader, arguments: [library]), loaded);
    }
    // A host's own library that links the object returns the heap too.
    final object = '${work.path}/steps.${LibraryKind.object.extension}',
        host = '${work.path}/host.${LibraryKind.shared.extension}';
    expect(
      (await command([
        'test/library/steps.dart',
        '--kind',
        'object',
        '--only-ssa',
        '-o',
        object,
      ])).code,
      0,
    );
    await compileSharedC(object, host, exports: ['step', 'list_sum']);
    expect(await runTestProgram(loader, arguments: [host]), loaded);
  });

  for (final kind in LibraryKind.values) {
    test(
      'the end of an export runs what it scheduled or threw, ${kind.name}',
      () async {
        final work = Directory.systemTemp.createTempSync('dartc-library-');
        addTearDown(() => work.deleteSync(recursive: true));
        final library = '${work.path}/language.${kind.extension}';
        final caller = '${work.path}/caller.exe';
        for (final strict in [false, true]) {
          final built = await command([
            'test/library/language.dart',
            '--kind',
            kind.name,
            if (strict) '--only-ssa',
            '--report-backend',
            '--header',
            '${work.path}/language.h',
            '-o',
            library,
          ]);
          expect(built, (
            code: 0,
            output: 'backend=ssa target=${target.label.replaceAll('_', '-')}\n',
            errors: '',
          ));
          await compileC([
            ...['-iquote', work.path, 'test/library/language.c'],
            ...[linkedBy(library), '-o', caller],
            if (kind == .shared && !Platform.isWindows)
              '-Wl,-rpath,${work.path}',
          ]);
          final run = (await runTestProgram(caller))!;
          expect(
            run.stdout,
            'square 5 of [5]\n25\nlater 3\nback\n'
            'turn 5\nBad state: after 18\ntimer 18\n36\n3.5\nfine\n',
          );
          expect(
            run.stderr,
            startsWith('Unhandled exception:\nBad state: no 3\n'),
          );
          expect(run.exitCode, isNot(0));
        }
      },
    );
  }
}
