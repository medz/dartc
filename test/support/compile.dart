/// Builds programs with the compiler of this checkout.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler.dart';
import 'package:dartc_command/dartc_command.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

export 'package:dartc/compiler.dart';

/// What tests build for, so that they can run what they build.
final target = hostTarget!;

/// The dartc that the tests start: the one that `DARTC` names, or none, and
/// then the compiler of this checkout runs here.
final _dartc = Platform.environment['DARTC'];

/// The libraries of this checkout.
final libraries = StandardLibraries.read(Directory.current.uri);

/// Builds the program at [path] into a temporary directory. It collects before
/// every allocation with [collectsAlways], and tells lines in its traces with
/// [tracesErrors], as `dartc run` has it do. With [linesRoot] it notes lines for
/// a file beside the program.
///
/// Throws [CompileFailure] if the program has an error or is not supported
/// yet.
Future<String> build(
  String path, {
  CompileOptions? options,
  bool collectsAlways = false,
  bool tracesErrors = false,
  String? linesRoot,
}) async {
  final (_, bytes) = await _answer('program', path, options, {
    'tracesErrors': tracesErrors,
    'linesRoot': linesRoot,
    'collectsAlways': collectsAlways,
  });
  return _written(bytes!);
}

/// Builds the co19 test at [path], which finds the [packages] of this checkout
/// or its own.
Future<String> buildCo19(
  String path, {
  String packages = '.dart_tool/package_config.json',
}) async {
  final (_, bytes) = await _answer('program', path, null, {
    'packages': packages,
  });
  return _written(bytes!);
}

/// Builds the library at [path], which programs load as [name] unless macOS
/// is to look for it at [installName].
///
/// Throws as [build] does.
Future<({Uint8List bytes, String header, Uint8List? linkedNames})> buildLibrary(
  String path,
  LibraryKind kind,
  CompileOptions options, {
  required String name,
  String? installName,
  bool collectsAlways = false,
}) async {
  final (facts, bytes) = await _answer('library', path, options, {
    'kind': kind.name,
    'name': name,
    'installName': installName,
    'collectsAlways': collectsAlways,
  });
  final names = facts['linkedNames'] as String?;
  return (
    bytes: bytes!,
    header: facts['header'] as String,
    linkedNames: names == null ? null : base64Decode(names),
  );
}

/// Asks the compiler for what `package:dartc` would ask it, and [more].
Future<Answer> _answer(
  String command,
  String path,
  CompileOptions? given, [
  Map<String, Object?> more = const {},
]) async {
  final options = given ?? CompileOptions(target: target);
  final request = {
    'command': command,
    'path': path,
    'target': options.target.name,
    'optimize': options.optimize,
    'define': options.define,
    'enableAsserts': options.enableAsserts,
    'collectsAlways': false,
    'isolatePerThread': options.isolatePerThread,
    'symbols': options.symbols,
    'threads': options.threads,
    ...more,
  };
  final answer = switch (_dartc) {
    null => await answerRequest(request, libraries),
    final dartc => await _asked(dartc, request),
  };
  if (answer.$1['problems'] case final List<Object?> problems) {
    throw CompileFailure([
      for (final problem in problems.cast<Map<String, Object?>>())
        SourceProblem(
          problem['path'] as String,
          problem['line'] as int,
          problem['column'] as int,
          problem['message'] as String,
          text: problem['text'] as String?,
          length: problem['length'] as int,
        ),
    ]);
  }
  if (answer.$1['ok'] != true) throw StateError('$path: ${answer.$1}');
  return answer;
}

/// What the [dartc] that `tool/build.dart --for-tests` builds answers.
Future<Answer> _asked(String dartc, Map<String, Object?> request) async {
  final file = File(_temporaryExecutable());
  final run = await Process.run(dartc, [
    '--answer',
    jsonEncode(request),
    file.path,
  ]);
  if (run.exitCode != 0) {
    throw StateError('dartc ended with ${run.exitCode}: ${run.stderr}');
  }
  final facts = jsonDecode(run.stdout as String) as Map<String, Object?>;
  return (facts, file.existsSync() ? file.readAsBytesSync() : null);
}

/// The path of a temporary executable holding [bytes]. co19 looks for a dot in
/// the name of its script.
String _written(Uint8List bytes) {
  final executable = _temporaryExecutable();
  writeProgram(bytes, executable);
  return executable;
}

String _temporaryExecutable() {
  final directory = Directory.systemTemp.createTempSync('dartc-test-');
  addTearDown(() => directory.deleteSync(recursive: true));
  return '${directory.path}/program.exe';
}

/// Builds the program at [path] by the command.
Future<String> buildByCommand(
  String path, {
  List<String> flags = const [],
}) async {
  final executable = _temporaryExecutable();
  await buildTo(executable, path, flags);
  return executable;
}

/// Builds [path] to [output] by the command, which must succeed and say
/// nothing.
Future<void> buildTo(String output, String path, List<String> flags) async =>
    expect(await command(['build', path, ...flags, '-o', output]), (
      code: 0,
      output: '',
      errors: '',
    ));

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

/// Runs [executable] as [runTestProgram] does and expects [result].
Future<void> expectResult(
  String executable,
  ({int exitCode, String stdout, String stderr}) result, {
  List<String> arguments = const [],
  Map<String, String>? environment,
  String? workingDirectory,
  String? reason,
}) async {
  final run = await runTestProgram(
    executable,
    arguments: arguments,
    environment: environment,
    workingDirectory: workingDirectory,
  );
  expect(run, result, reason: reason);
}

/// Linux refuses to run a file that any process holds open for writing
/// (ETXTBSY). Tests in this process write programs while others start
/// theirs, so a child forked during a write holds that descriptor until it
/// executes its own program. That exec ends the refusal, so this loop ends.
Future<Process> startProgram(
  String executable, [
  List<String> arguments = const [],
  Map<String, String>? environment,
  String? workingDirectory,
]) async {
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
  process = await startProgram(
    executable,
    arguments,
    environment,
    workingDirectory,
  );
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

/// What [build] gives, or null after skipping the test with the reason that it
/// is not supported yet.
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

/// Whether [problem] says what is not supported yet.
bool isUnsupported(SourceProblem problem) =>
    problem.message.startsWith(unsupported);

const unsupported = 'not supported yet: ';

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

/// Runs the `dartc` command with [arguments]: the one that `DARTC` names, or
/// else that of this checkout.
Future<CommandResult> command(List<String> arguments) async {
  if (_dartc case final dartc?) {
    final run = await Process.run(dartc, arguments);
    return (
      code: run.exitCode,
      output: run.stdout as String,
      errors: run.stderr as String,
    );
  }
  final output = StringBuffer(), errors = StringBuffer();
  final code = await runCommand(
    arguments,
    libraries,
    output: output,
    errors: errors,
  );
  return (code: code, output: '$output', errors: '$errors');
}
