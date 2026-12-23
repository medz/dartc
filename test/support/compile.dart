/// Builds programs with the `pub/` compiler alone, or as the command does by
/// default. Until `pub/` builds dartc, it reaches `pub/` through the wiring in
/// `src/`, which only this file names.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/driver.dart'
    show
        Backend,
        Program,
        Sources,
        SsaExecutableContract,
        buildExecutable,
        packagedSdk,
        packagedSdkFor,
        runCommand,
        writeProgram;
import 'package:dartc_compiler/source.dart' show SourceSnapshot;
import 'package:test/test.dart';

export 'package:dartc/compiler_api.dart';
export 'package:dartc_compiler/driver.dart'
    show
        Backend,
        SsaExecutableContract,
        SsaObjectContract,
        buildLibrary,
        packagedSdk;

/// What tests build for, so that they can run what they build.
final target = hostTarget!;
final _sdk = packagedSdk(target);
Sources? _fixtures;

/// Share library analysis for the lifetime of a suite of immutable programs.
Future<void> setUpFixtures() async {
  _fixtures = await _sourcesAt(Directory.current.resolveSymbolicLinksSync());
}

Future<String> _packages() async =>
    File.fromUri((await Isolate.packageConfig)!).path;

Future<Sources> _sourcesAt(String root) async =>
    Sources(root, (await _sdk).standard, packages: await _packages());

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
final class Co19Compiler() {
  Sources? _sources;
  SourceSnapshot? _snapshot;

  Future<void> close() async {
    await _snapshot?.close();
    _sources = null;
    _snapshot = null;
  }

  Future<Program> _read(String file) async {
    final sources = _sources ??= await _sourcesAt(file);
    try {
      return await sources.load(file);
    } catch (error) {
      // Ordinary diagnostics leave the session usable. A parser crash can
      // leave a partial file that even dispose cannot read.
      if (error is! CompileFailure) _sources = null;
      rethrow;
    }
  }

  Future<({String executable, Backend backend, SourceProblem? fallback})> build(
    String path, {
    required bool onlySsa,
  }) async {
    final file = File(path).resolveSymbolicLinksSync();
    final built = await buildExecutable(
      file,
      await _sdk,
      CompileOptions(target: target),
      program: await _read(file),
      snapshot: onlySsa
          ? null
          : _snapshot ??= SourceSnapshot(file, await _sdk, await _packages()),
      onlySsa: onlySsa,
    );
    return (
      executable: _written(built.bytes),
      backend: built.backend,
      fallback: built.fallback,
    );
  }
}

/// The path of a temporary executable holding [bytes]. co19 looks for a dot in
/// the name of its script.
String _written(Uint8List bytes) {
  final directory = Directory.systemTemp.createTempSync('dartc-test-');
  addTearDown(() => directory.deleteSync(recursive: true));
  final executable = '${directory.path}/program.exe';
  writeProgram(bytes, executable);
  return executable;
}

/// Builds the program at [path] by the ordinary command and with `--only-ssa`.
/// `pub/` must build it both times, and both give the program returned.
Future<String> buildByCommand(
  String path, {
  List<String> flags = const [],
}) async {
  final directory = Directory.systemTemp.createTempSync('dartc-test-');
  addTearDown(() => directory.deleteSync(recursive: true));
  final executable = '${directory.path}/program.exe';
  final programs = <Uint8List>[];
  for (final strict in [false, true]) {
    final result = await command([
      path,
      ...flags,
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
    programs.add(File(executable).readAsBytesSync());
  }
  expect(programs.last, programs.first);
  return executable;
}

/// Runs [executable], which passes by exiting normally with [output], when
/// given.
Future<void> expectRuns(
  String executable, {
  String? output,
  Map<String, String>? environment,
}) async {
  final result = await runTestProgram(executable, environment: environment);
  if (result == null) return;
  expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  if (output != null) expect(result.stdout, output, reason: result.stderr);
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
    process.stdout.transform(utf8.decoder).join(),
    process.stderr.transform(utf8.decoder).join(),
  ).wait;
  // `print` ends a line as the system does.
  final printed = Platform.isWindows ? out.replaceAll('\r\n', '\n') : out;
  if (stopped) {
    printOnFailure('Stopped after:\n$printed$err');
    return null;
  }
  return (exitCode: code, stdout: printed, stderr: err);
}

/// What [build] gives, or null after skipping the test with the reason
/// `pub/` cannot build it yet.
Future<T?> unlessUnsupported<T>(
  Future<T> build, {
  void Function(SourceProblem)? onRefused,
}) async {
  try {
    return await build;
  } on CompileFailure catch (failure) {
    if (!failure.problems.every(isUnsupported)) rethrow;
    onRefused?.call(failure.problems.first);
    markTestSkipped('${failure.problems.first}');
    return null;
  }
}

/// Whether [problem] says what `pub/` does not support yet.
bool isUnsupported(SourceProblem problem) =>
    problem.message.startsWith(unsupported);

const unsupported = 'Not supported yet: ';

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
