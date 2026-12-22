@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

/// C programs call Dart functions that `pub/` compiles into an object, a
/// static library or a shared library, through the header it writes.
void main() {
  final plain = CompileOptions(target: target);
  for (final (program, kind, options, callerSource, bodies, output) in [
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
          '5 1 -2147483648 1333333000 10201\n',
        ),
    // A straight-line entry that allocates still takes turns with the heap.
    for (final kind in [LibraryKind.object, LibraryKind.shared])
      for (final options in [
        plain,
        CompileOptions(target: target, optimizations: {}),
      ])
        ('pairs', kind, options, 'threads', ['pairSum'], '40000000000\n'),
    for (final kind in LibraryKind.values)
      for (final options in [
        plain,
        CompileOptions(target: target, collectsAlways: true),
      ])
        (
          'reentry',
          kind,
          options,
          'reentry',
          ['outer', 'inner', 'sum'],
          '33\n4950\n',
        ),
    ('bindings', LibraryKind.object, plain, 'bindings', ['deposit'], '11 15\n'),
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
        'numbers\n',
      ),
    for (final options in [
      plain,
      CompileOptions(target: target, collectsAlways: true),
    ])
      (
        'throws',
        LibraryKind.shared,
        options,
        'throws',
        ['settled'],
        '106 142 86 102\n',
      ),
    // The process ends as the host decides, at the end of its own stack.
    for (final kind in LibraryKind.values)
      ('depth', kind, plain, 'depth', ['depth'], '1 7\n1 1 1 1 1 1\n'),
    // The native entry resumes a generic callback and catches its throw.
    for (final kind in [LibraryKind.static, LibraryKind.shared])
      ('features', kind, plain, 'features', ['evaluate'], '13\n'),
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
      final extension = switch (kind) {
        .object => 'o',
        .static => 'a',
        .shared => target.system == .macos ? 'dylib' : 'so',
      };
      final library = '${work.path}/$program.$extension';
      final (:bytes, :header, backend: _, fallback: _) = await buildLibrary(
        source,
        kind,
        await packagedSdk(target),
        name: library,
        options: options,
        ssaContract: SsaObjectContract(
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
        if (kind == .shared) '-Wl,-rpath,${work.path}',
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

  test('powers preserve the result kind through numeric operators', () async {
    final work = Directory.systemTemp.createTempSync('dartc-numbers-');
    addTearDown(() => work.deleteSync(recursive: true));
    final executable = '${work.path}/calculation';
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
        final run = await Process.run(executable, List.filled(count, 'x'));
        expect(
          (run.exitCode, run.stdout),
          (0, output),
          reason: '${run.stderr}',
        );
      }
    }
  });

  test('a command builds a shared library a C host loads', () async {
    final work = Directory.systemTemp.createTempSync('dartc-library-');
    addTearDown(() => work.deleteSync(recursive: true));
    final library =
        '${work.path}/steps.${target.system == .macos ? 'dylib' : 'so'}';
    final loader = '${work.path}/loader';
    final cc = await Process.run('cc', [
      '-Wall',
      '-Werror',
      File('test/library/loader.c').absolute.path,
      if (target.system != .macos) '-ldl',
      '-o',
      loader,
    ]);
    expect(cc.exitCode, 0, reason: '${cc.stderr}');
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
      final run = await Process.run(loader, [library]);
      expect(
        (run.exitCode, run.stdout),
        (0, '5 1333333000\n'),
        reason: '${run.stderr}',
      );
    }
    // A host's own library that links the object returns the heap too.
    final object = '${work.path}/steps.o',
        host = '${work.path}/host.${target.system == .macos ? 'dylib' : 'so'}';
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
    final linked = await Process.run('cc', ['-shared', object, '-o', host]);
    expect(linked.exitCode, 0, reason: '${linked.stderr}');
    final run = await Process.run(loader, [host]);
    expect(
      (run.exitCode, run.stdout),
      (0, '5 1333333000\n'),
      reason: '${run.stderr}',
    );
  });

  for (final (kind, extension) in [
    ('object', 'o'),
    ('static', 'a'),
    ('shared', target.system == .macos ? 'dylib' : 'so'),
  ]) {
    test(
      'the end of an export runs what it scheduled or threw, $kind',
      () async {
        final work = Directory.systemTemp.createTempSync('dartc-library-');
        addTearDown(() => work.deleteSync(recursive: true));
        final library = '${work.path}/language.$extension';
        final caller = '${work.path}/caller';
        for (final strict in [false, true]) {
          final built = await command([
            'test/library/language.dart',
            '--kind',
            kind,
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
          final cc = await Process.run('cc', [
            '-Wall',
            '-Werror',
            '-iquote',
            work.path,
            'test/library/language.c',
            library,
            if (kind == 'shared') '-Wl,-rpath,${work.path}',
            '-o',
            caller,
          ]);
          expect(cc.exitCode, 0, reason: '${cc.stderr}');
          final run = await Process.run(caller, const []);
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
