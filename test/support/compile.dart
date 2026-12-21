/// Builds programs with the `pub/` compiler alone, or with both compilers as
/// the command does by default for co19's mixed run. Until `pub/` builds dartc,
/// it reaches `pub/` through the wiring in `src/`, which only this file names.
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/driver.dart'
    show
        Backend,
        Ownership,
        SsaExecutableContract,
        buildExecutable,
        packagedSdk,
        packagedSdkFor,
        runCommand,
        writeProgram;
import 'package:dartc_compiler/source.dart' show SourceProgram, SourceSnapshot;
import 'package:test/test.dart';

export 'package:dartc/compiler_api.dart';
export 'package:dartc_compiler/driver.dart'
    show
        Backend,
        Ownership,
        SsaExecutableContract,
        SsaObjectContract,
        buildLibrary,
        packagedSdk;

/// What tests build for, so that they can run what they build.
final target = hostTarget!;
final _sdk = packagedSdk(target);
SourceSnapshot? _fixtures;

/// Share library analysis for the lifetime of a suite of immutable programs.
Future<void> setUpFixtures() async {
  final sources = SourceSnapshot(
    Directory.current.resolveSymbolicLinksSync(),
    await _sdk,
    File.fromUri((await Isolate.packageConfig)!).path,
  );
  _fixtures = sources;
  addTearDown(sources.close);
}

/// Builds the program at [path] into a temporary directory.
///
/// Throws [CompileFailure] if the program has an error or `pub/` does not
/// support it yet.
Future<String> build(
  String path, {
  CompileOptions? options,
  SsaExecutableContract? contract,
}) async {
  final built = await buildExecutable(
    path,
    await _sdk,
    options ?? CompileOptions(target: target),
    program: await _fixtures?.load(File(path).resolveSymbolicLinksSync()),
    onlySsa: true,
    contract: contract,
  );
  return _written(built.bytes);
}

/// One worker owns a fixed co19 checkout, host SDK and package configuration.
/// Only the two builds of the current entry share a checked program or errors.
final class Co19Compiler() {
  SourceSnapshot? _analysis;
  ({String path, SourceProgram Function() read})? _entry;

  Future<void> close() async {
    _entry = null;
    await _analysis?.close();
    _analysis = null;
  }

  Future<SourceProgram Function()> _read(String path) async {
    final file = File(path).resolveSymbolicLinksSync();
    final analysis = _analysis ??= SourceSnapshot(
      file,
      await _sdk,
      File.fromUri((await Isolate.packageConfig)!).path,
    );
    try {
      final program = await analysis.load(file);
      return () => program;
    } catch (error, stack) {
      // Ordinary diagnostics leave the session usable. A parser crash can
      // leave a partial file that even dispose cannot read.
      if (error is! CompileFailure) _analysis = null;
      // Errors on a Future cannot cross the two tests' error zones.
      return () => Error.throwWithStackTrace(error, stack);
    }
  }

  Future<({String executable, Backend backend, Ownership functions})> build(
    String path, {
    required bool mixed,
  }) async {
    if (_entry?.path != path) _entry = (path: path, read: await _read(path));
    final built = await buildExecutable(
      path,
      await _sdk,
      CompileOptions(target: target),
      program: _entry!.read(),
      onlySsa: !mixed,
    );
    return (
      executable: _written(built.bytes),
      backend: built.backend,
      functions: built.functions,
    );
  }
}

/// The path of a temporary executable holding [bytes].
String _written(Uint8List bytes) {
  final directory = Directory.systemTemp.createTempSync('dartc-test-');
  addTearDown(() => directory.deleteSync(recursive: true));
  final executable = '${directory.path}/program';
  writeProgram(bytes, executable);
  return executable;
}

/// Builds the program at [path] with both compilers: `pub/` builds at least
/// the top-level functions named [bodies], and the existing compiler the rest.
Future<String> buildMixed(
  String path,
  Set<String> bodies, {
  Set<({String library, String name})> services = const {},
  Set<(String, String)> callsToLegacy = const {},
  Set<(String, String)> inlinedFromLegacy = const {},
  Map<String, bool> guardedReservations = const {},
  Set<String> calledFromLegacy = const {},
  CompileOptions? options,
}) async {
  final library = Uri.file(File(path).absolute.path).toString();
  final built = await buildExecutable(
    path,
    await _sdk,
    options ?? CompileOptions(target: target),
    program: await _fixtures?.load(File(path).resolveSymbolicLinksSync()),
    contract: SsaExecutableContract(
      requiredBodies: {
        for (final name in bodies) (library: library, name: name),
        ...services,
      },
      calledFromLegacy: {
        for (final name in calledFromLegacy) (library: library, name: name),
      },
      callsToLegacy: {
        for (final (from, to) in callsToLegacy)
          ((library: library, name: from), (library: library, name: to)),
      },
      guardedReservations: {
        for (final e in guardedReservations.entries)
          (library: library, name: e.key): e.value,
      },
      inlinedFromLegacy: {
        for (final (from, to) in inlinedFromLegacy)
          ((library: library, name: from), (library: library, name: to)),
      },
      allowsLegacy: true,
    ),
  );
  return _written(built.bytes);
}

/// Builds and runs the program at [path], which passes by exiting normally
/// with [output], when given, or skips the test with the reason `pub/`
/// cannot build it yet.
Future<void> buildAndRun(
  String path, {
  String? output,
  CompileOptions? options,
}) async {
  final executable = await unlessUnsupported(build(path, options: options));
  if (executable != null) await expectRuns(executable, output: output);
}

/// Runs [executable], which passes by exiting normally with [output], when
/// given.
Future<void> expectRuns(String executable, {String? output}) async {
  final result = await runTestProgram(executable);
  if (result == null) return;
  expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  if (output != null) expect(result.stdout, output);
}

/// Linux refuses to run a file that any process holds open for writing
/// (ETXTBSY). Tests in this process write programs while others start
/// theirs, so a child forked during a write holds that descriptor until it
/// executes its own program. That exec ends the refusal, so this loop ends.
Future<Process> _start(
  String executable,
  List<String> arguments,
  Map<String, String>? environment,
  String? workingDirectory,
) async {
  while (true) {
    try {
      return await Process.start(
        executable,
        arguments,
        environment: environment,
        workingDirectory: workingDirectory,
      );
    } on ProcessException catch (e) {
      if (e.errorCode != 26) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }
}

/// Collect both streams and stop the child if the test times out.
Future<({int exitCode, String stdout, String stderr})?> runTestProgram(
  String executable, {
  List<String> arguments = const [],
  Map<String, String>? environment,
  String? workingDirectory,
}) async {
  // A test timeout must not leave a running program for the next entry,
  // even one that starts after the test ended.
  Process? process;
  var ended = false, stopped = false;
  addTearDown(() async {
    ended = true;
    if (process?.kill(ProcessSignal.sigkill) ?? false) {
      stopped = true;
      await process!.exitCode;
    }
  });
  process = await _start(executable, arguments, environment, workingDirectory);
  if (ended) {
    process.kill(ProcessSignal.sigkill);
    return null;
  }
  await process.stdin.close();
  final (code, out, err) = await (
    process.exitCode,
    process.stdout.transform(systemEncoding.decoder).join(),
    process.stderr.transform(systemEncoding.decoder).join(),
  ).wait;
  return stopped ? null : (exitCode: code, stdout: out, stderr: err);
}

/// What [build] gives, or null after skipping the test with the reason
/// `pub/` cannot build it yet.
Future<T?> unlessUnsupported<T>(Future<T> build) async {
  try {
    return await build;
  } on CompileFailure catch (failure) {
    if (!failure.problems.every(isUnsupported)) rethrow;
    markTestSkipped('${failure.problems.first}');
    return null;
  }
}

/// Whether [problem] says what `pub/` does not support yet.
bool isUnsupported(SourceProblem problem) =>
    problem.message.startsWith('Not supported yet: ');

/// Builds the Linux tracer, which observes a program that has no libc to
/// interpose, and returns its path.
Future<String> buildTrace(String directory) async {
  final trace = '$directory/trace';
  final built = await Process.run('cc', [
    '-Wall',
    '-Werror',
    '-O2',
    'test/parallel/linux.c',
    '-o',
    trace,
  ]);
  expect(built.exitCode, 0, reason: '${built.stderr}');
  return trace;
}

typedef CommandResult = ({int code, String output, String errors});

/// Runs the `dartc` command with [arguments].
Future<CommandResult> command(
  List<String> arguments, {
  void Function(CompileOptions)? checkOptions,
}) async {
  final output = StringBuffer(), errors = StringBuffer();
  final code = await runCommand(
    arguments,
    output: output,
    errors: errors,
    sdk: (options) {
      checkOptions?.call(options);
      return packagedSdkFor(options);
    },
  );
  return (code: code, output: '$output', errors: '$errors');
}
