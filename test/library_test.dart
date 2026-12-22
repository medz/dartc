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
    // The native entry resumes a generic callback and catches its throw.
    // The existing compiler builds it, so no body has to come from pub/.
    for (final kind in [LibraryKind.static, LibraryKind.shared])
      ('features', kind, plain, 'features', null, '13\n'),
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
        .shared => target == .macosArm64 ? 'dylib' : 'so',
      };
      final library = '${work.path}/$program.$extension';
      final (:bytes, :header, backend: _, fallback: _) = await buildLibrary(
        source,
        kind,
        await packagedSdk(target),
        name: library,
        options: options,
        ssaContract: bodies == null
            ? null
            : SsaObjectContract(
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
        '${work.path}/steps.${target == .macosArm64 ? 'dylib' : 'so'}';
    final loader = '${work.path}/loader';
    final cc = await Process.run('cc', [
      '-Wall',
      '-Werror',
      File('test/library/loader.c').absolute.path,
      if (target != .macosArm64) '-ldl',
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
        host = '${work.path}/host.${target == .macosArm64 ? 'dylib' : 'so'}';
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

  test('a library that SSA refuses tells the reason', () async {
    final work = Directory.systemTemp.createTempSync('dartc-library-');
    addTearDown(() => work.deleteSync(recursive: true));
    final source = File('test/library/features.dart').absolute.path;
    final refused = '${work.path}/strict';
    List<String> arguments(bool strict) => [
      source,
      '--kind',
      'shared',
      if (strict) '--only-ssa',
      '--report-backend',
      '-o',
      strict ? refused : '${work.path}/features',
    ];
    final built = await command(arguments(false));
    expect(built.code, 0, reason: built.errors);
    // The C entry is an async function's caller, which SSA leaves out.
    final problem = '$source:8:13: Not supported yet: ';
    expect(
      built.output,
      startsWith(
        'backend=legacy target=${target.label.replaceAll('_', '-')}\n',
      ),
    );
    expect(built.output, contains(problem));
    final strict = await command(arguments(true));
    expect(strict.code, 1);
    expect(strict.errors, contains(problem));
    expect(File(refused).existsSync(), isFalse);
  });
}
