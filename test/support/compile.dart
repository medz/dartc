/// Builds programs with the `pub/` compiler alone. Until `pub/` builds dartc,
/// it reaches `pub/` through the wiring in `src/`, which only this file names.
library;

import 'dart:io';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/driver.dart'
    show buildExecutable, packagedSdk, writeProgram;
import 'package:test/test.dart';

export 'package:dartc/compiler_api.dart';
export 'package:dartc_compiler/driver.dart'
    show
        SsaObjectContract,
        buildLibrary,
        packagedSdk,
        packagedSdkFor,
        runCommand;

/// What tests build for, so that they can run what they build.
final target = hostTarget!;
final _sdk = packagedSdk(target);

/// Builds the program at [path] into a temporary directory.
///
/// Throws [CompileFailure] if the program has an error or `pub/` does not
/// support it yet.
Future<String> build(String path, {CompileOptions? options}) async {
  final built = await buildExecutable(
    path,
    await _sdk,
    options ?? CompileOptions(target: target),
    requireSsa: true,
  );
  final directory = Directory.systemTemp.createTempSync('dartc-test-');
  addTearDown(() => directory.deleteSync(recursive: true));
  final executable = '${directory.path}/program';
  writeProgram(built.bytes, executable);
  return executable;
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
  if (executable == null) return;
  final run = await Process.run(executable, const []);
  expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
  if (output != null) expect(run.stdout, output);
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
