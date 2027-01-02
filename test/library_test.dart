@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/c.dart';
import 'support/compile.dart';

/// C programs call Dart functions that dartc compiles into an object, a
/// static library or a shared library, through the header it writes.
void main() {
  const plain = '';
  const straight = ' without simplification';
  const collecting = ' collecting always';
  for (final (program, kind, mode, callerSource) in [
    // Dart's addition wraps where C's would overflow. Each list_sum call
    // allocates its own list, in both MIR modes and collecting always.
    for (final kind in LibraryKind.values)
      for (final mode in [plain, straight, collecting])
        ('steps', kind, mode, 'caller'),
    // A straight-line entry that allocates still takes turns with the heap.
    for (final kind in [LibraryKind.object, LibraryKind.shared])
      for (final mode in [plain, straight]) ('pairs', kind, mode, 'threads'),
    for (final kind in LibraryKind.values)
      for (final mode in [plain, straight, collecting])
        ('isolates', kind, mode, 'isolates'),
    for (final kind in LibraryKind.values)
      for (final mode in [plain, collecting])
        ('reentry', kind, mode, 'reentry'),
    for (final kind in LibraryKind.values)
      for (final mode in [plain, collecting])
        ('callbacks', kind, mode, 'callbacks'),
    ('bindings', LibraryKind.object, plain, 'bindings'),
    for (final kind in LibraryKind.values) ('numbers', kind, plain, 'numbers'),
    for (final mode in [plain, collecting])
      ('throws', LibraryKind.shared, mode, 'throws'),
    for (final kind in LibraryKind.values) ('workers', kind, plain, 'workers'),
    for (final kind in LibraryKind.values) ('places', kind, plain, 'places'),
    // A table names the constants for the types.
    for (final kind in LibraryKind.values) ('types', kind, plain, 'types'),
    // The process ends as the host decides, at the end of its own stack.
    for (final kind in LibraryKind.values) ('depth', kind, plain, 'depth'),
    // The native entry resumes a generic callback and catches its throw.
    for (final kind in [LibraryKind.static, LibraryKind.shared])
      ('features', kind, plain, 'features'),
  ]) {
    test('C calls $program from ${kind.name} output$mode', () async {
      final work = Directory.systemTemp.createTempSync('dartc-library-');
      addTearDown(() => work.deleteSync(recursive: true));
      final linked = await buildForC(
        File('test/library/$program.dart').absolute.path,
        kind,
        directory: work.path,
        options: CompileOptions(target: target, optimize: mode != straight),
        collectsAlways: mode == collecting,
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

  test('the last descendant of a library isolate unloads it', () async {
    final work = Directory.systemTemp.createTempSync('dartc-library-');
    addTearDown(() => work.deleteSync(recursive: true));
    await buildForC(
      File('test/library/unload.dart').absolute.path,
      .shared,
      directory: work.path,
      options: CompileOptions(target: target),
    );
    final caller = '${work.path}/caller.exe';
    await compileC(['test/library/unload.c', '-o', caller]);
    await expectResult(
      caller,
      (exitCode: 0, stdout: 'done\nunloaded\n' * 3, stderr: ''),
      arguments: ['${work.path}/unload.${LibraryKind.shared.extension}'],
    );
  });

  for (final own in [false, true]) {
    for (final (kind, collectsAlways) in [
      for (final kind in LibraryKind.values) (kind, false),
      (LibraryKind.shared, true),
    ]) {
      final mode = own ? 'of their own' : 'that they share';
      final stress = collectsAlways ? ' collecting always' : '';
      test('threads use an isolate $mode, ${kind.name}$stress', () async {
        final work = Directory.systemTemp.createTempSync('dartc-library-');
        addTearDown(() => work.deleteSync(recursive: true));
        final linked = await buildForC(
          File('test/library/hosts.dart').absolute.path,
          kind,
          directory: work.path,
          options: CompileOptions(target: target, isolatePerThread: own),
          collectsAlways: collectsAlways,
        );
        final caller = '${work.path}/caller.exe';
        await compileC([
          ...['-iquote', work.path, '-DOWN=${own ? 1 : 0}'],
          ...['test/library/hosts.c', linked, '-o', caller],
          if (kind == .shared && !Platform.isWindows) '-Wl,-rpath,${work.path}',
        ]);
        await expectRuns(caller, output: 'fine\n');
        // Another thread can only enter what the host shares.
        final other = await runTestProgram(caller, arguments: ['x']);
        expect(other?.exitCode, own ? isNot(0) : anyOf(isNull, 0));
        if (own) {
          final late = await runTestProgram(caller, arguments: ['x', 'x', 'x']);
          expect(late?.exitCode, isNot(0));
        }
        for (var i = 0; i < 20; i++) {
          await expectResult(
            caller,
            (exitCode: 7, stdout: '', stderr: ''),
            arguments: ['x', 'x'],
          );
        }
        if (kind != .shared || collectsAlways) return;
        final loader = '${work.path}/loader.exe';
        await compileC(['test/library/unload_busy.c', '-o', loader]);
        await expectResult(
          loader,
          (exitCode: 0, stdout: 'fine\n', stderr: ''),
          arguments: ['${work.path}/hosts.${kind.extension}'],
        );
      });
    }
  }

  test('only the end of a library gives back what its objects hold', () async {
    final work = Directory.systemTemp.createTempSync('dartc-library-');
    addTearDown(() => work.deleteSync(recursive: true));
    await buildForC(
      File('test/library/held.dart').absolute.path,
      .shared,
      directory: work.path,
      options: CompileOptions(target: target),
    );
    final caller = '${work.path}/caller.exe';
    await compileC([
      ...['-iquote', work.path],
      ...['test/library/held.c', '-o', caller],
    ]);
    final library = '${work.path}/held.${LibraryKind.shared.extension}';
    for (final (arguments, exitCode) in [
      ([library], 7),
      ([library, 'unload'], 0),
    ]) {
      await expectResult(caller, (
        exitCode: exitCode,
        stdout: '',
        stderr: '',
      ), arguments: arguments);
    }
  });

  test('C reads the isolate batch example on return', () async {
    final work = Directory.systemTemp.createTempSync('dartc-library-');
    addTearDown(() => work.deleteSync(recursive: true));
    final linked = await buildForC(
      File('example/isolate_batch/batch.dart').absolute.path,
      .static,
      directory: work.path,
      options: CompileOptions(target: target),
    );
    final caller = '${work.path}/caller.exe';
    await compileC([
      '-iquote',
      work.path,
      'example/isolate_batch/main.c',
      linked,
      '-o',
      caller,
    ]);
    await expectRuns(caller, output: 'batch 1: 65 66 0\nbatch 2: 0 90 81\n');
  });

  test('a library can have isolates and nothing else', () async {
    final work = Directory.systemTemp.createTempSync('dartc-library-');
    addTearDown(() => work.deleteSync(recursive: true));
    for (final kind in LibraryKind.values) {
      final linked = await buildForC(
        File('test/library/counter.dart').absolute.path,
        kind,
        directory: work.path,
        options: CompileOptions(target: target, isolatePerThread: true),
      );
      final caller = '${work.path}/caller.exe';
      await compileC([
        ...['-iquote', work.path],
        ...['test/library/counter.c', linked, '-o', caller],
        if (kind == .shared && !Platform.isWindows) '-Wl,-rpath,${work.path}',
      ]);
      await expectRuns(caller, output: '3 5 0\n');
    }
  });

  test('mobile libraries can start isolates', () async {
    for (final (platform, kind) in [
      (Target.androidArm64, LibraryKind.shared),
      (Target.iosArm64, LibraryKind.static),
    ]) {
      final library = await buildLibrary(
        File('test/library/isolates.dart').absolute.path,
        kind,
        CompileOptions(target: platform, isolatePerThread: true),
        name: 'isolates',
      );
      expect(library.header, contains('// Each thread that calls'));
      expect(library.header, contains('spawn_probe'));
    }
  });

  test('a library whose isolate ends leaves its host alone', () async {
    final work = Directory.systemTemp.createTempSync('dartc-library-');
    addTearDown(() => work.deleteSync(recursive: true));
    final outputs = File('test/library/leaving.out').readAsStringSync();
    for (final (LibraryKind kind, :optimize, :collectsAlways) in [
      (.shared, optimize: true, collectsAlways: false),
      (.object, optimize: false, collectsAlways: false),
      (.object, optimize: true, collectsAlways: true),
    ]) {
      final linked = await buildForC(
        File('test/library/leaving.dart').absolute.path,
        kind,
        directory: work.path,
        options: CompileOptions(target: target, optimize: optimize),
        collectsAlways: collectsAlways,
      );
      final caller = '${work.path}/caller.exe';
      await compileC([
        ...['-iquote', work.path],
        ...['test/library/leaving.c', linked, '-o', caller],
        if (kind == .shared && !Platform.isWindows) '-Wl,-rpath,${work.path}',
      ]);
      for (final (way, output) in outputs.split('--\n').indexed) {
        await expectResult(caller, (
          exitCode: 17,
          stdout: output,
          stderr: '',
        ), arguments: List.filled(way, 'x'));
      }
    }
  });

  test('a command does the same list work as the C caller', () async {
    final work = Directory.systemTemp.createTempSync('dartc-library-');
    addTearDown(() => work.deleteSync(recursive: true));
    final executable = '${work.path}/sums.exe';
    final result = await command([
      'build',
      'test/library/sums.dart',
      '-o',
      executable,
    ]);
    expect(result, (code: 0, output: '', errors: ''));
    await expectRuns(executable, output: '1333333000\n');
  });

  test('powers preserve the result kind through numeric operators', () async {
    final work = Directory.systemTemp.createTempSync('dartc-numbers-');
    addTearDown(() => work.deleteSync(recursive: true));
    final executable = '${work.path}/calculation.exe';
    final result = await command([
      'build',
      'test/library/calculation.dart',
      '-o',
      executable,
    ]);
    expect(result, (code: 0, output: '', errors: ''));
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
      await expectResult(executable, (
        exitCode: 0,
        stdout: output,
        stderr: '',
      ), arguments: List.filled(count, 'x'));
    }
  });

  test('a command builds a shared library a C host loads', () async {
    final work = Directory.systemTemp.createTempSync('dartc-library-');
    addTearDown(() => work.deleteSync(recursive: true));
    final library = '${work.path}/steps.${LibraryKind.shared.extension}';
    final loader = '${work.path}/loader.exe';
    await compileC(['test/library/loader.c', '-o', loader]);
    const loaded = (exitCode: 0, stdout: '5 1333333000\n', stderr: '');
    final result = await command([
      'build',
      'test/library/steps.dart',
      '--emit',
      'shared',
      '-o',
      library,
    ]);
    expect(result, (code: 0, output: '', errors: ''));
    await expectResult(loader, loaded, arguments: [library]);
    // A host's own library that links the object returns the heap too.
    final object = '${work.path}/steps.${LibraryKind.object.extension}',
        host = '${work.path}/host.${LibraryKind.shared.extension}';
    expect(
      (await command([
        'build',
        'test/library/steps.dart',
        '--emit',
        'object',
        '-o',
        object,
      ])).code,
      0,
    );
    await compileSharedC(object, host, exports: ['step', 'list_sum']);
    await expectResult(loader, loaded, arguments: [host]);
  });

  test('where a library is compiled is not part of it', () async {
    final work = Directory('.dart_tool').createTempSync('library-');
    addTearDown(() => work.deleteSync(recursive: true));
    final source = File('test/library/language.dart');
    for (final system in ['macos_arm64', 'linux_x64', 'windows_x64']) {
      final built = <List<int>>[];
      for (final place in ['here', 'elsewhere']) {
        final directory = '${work.path}/$place';
        Directory(directory).createSync();
        source.copySync('$directory/language.dart');
        final result = await command([
          'build',
          ...['$directory/language.dart', '--emit=shared', '--symbols'],
          '--target=$system',
          if (system == 'macos_arm64') '--install-name=language',
          ...['-o', '$directory/language'],
        ]);
        expect(result, (code: 0, output: '', errors: ''));
        built.add(File('$directory/language').readAsBytesSync());
      }
      expect(built.first, built.last, reason: system);
    }
  });

  test('a library for each system can use HTTPS', () async {
    final work = Directory('.dart_tool').createTempSync('library-');
    addTearDown(() => work.deleteSync(recursive: true));
    for (final system in ['macos_arm64', 'linux_x64', 'windows_x64']) {
      final result = await command([
        ...['build', 'test/library/https.dart', '--emit=object'],
        ...['--target=$system', '-o', '${work.path}/https.o'],
      ]);
      expect(result, (code: 0, output: '', errors: ''), reason: system);
    }
  });

  for (final kind in LibraryKind.values) {
    test(
      'the end of an export runs what it scheduled or threw, ${kind.name}',
      () async {
        final work = Directory.systemTemp.createTempSync('dartc-library-');
        addTearDown(() => work.deleteSync(recursive: true));
        final library = '${work.path}/language.${kind.extension}';
        final caller = '${work.path}/caller.exe';
        final built = await command([
          'build',
          'test/library/language.dart',
          '--emit',
          kind.name,
          '--header',
          '${work.path}/language.h',
          '-o',
          library,
        ]);
        expect(built, (code: 0, output: '', errors: ''));
        await compileC([
          ...['-iquote', work.path, 'test/library/language.c'],
          ...[linkedBy(library), '-o', caller],
          if (kind == .shared && !Platform.isWindows) '-Wl,-rpath,${work.path}',
        ]);
        final run = await runTestProgram(caller);
        if (run == null) return;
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
      },
    );
  }
}
