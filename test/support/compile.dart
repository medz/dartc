/// Builds programs with the compiler of this checkout.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_command/dartc_command.dart';
import 'package:dartc_digest/dartc_digest.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

export 'package:dartc/compiler_api.dart';
export 'package:dartc_command/dartc_command.dart' show buildLibrary;

/// The system that this run builds ahead for, as `DARTC_PREPARE` names it.
final Target? _preparedFor = switch (Platform.environment['DARTC_PREPARE']) {
  null => null,
  final label => Target.values.firstWhere((target) => target.label == label),
};

/// Whether this run only keeps what the suites of another system build. It runs
/// no program and no C compiler, so each test goes on to its next build.
final preparing = _preparedFor != null;

/// What tests build for, so that they can run what they build.
final target = _preparedFor ?? hostTarget!;

/// Where [keptOutputs] are.
final _store = Platform.environment['DARTC_OUTPUTS'];

/// Writes the files [outputs] that [make] compiles from [source], or copies
/// what a run that was [preparing] on another host kept of the same [request].
/// Both hosts hold the same checkout, and a program or a library is the same
/// wherever it is compiled, so only the time differs. What was not kept is
/// compiled here. `used` in the store tells which of the two happened.
Future<void> keptOutputs(
  List<String> request,
  String source,
  List<String> outputs,
  Future<void> Function() make,
) async {
  final store = _store;
  if (store == null) return make();
  String portable(String text) => text.replaceAll('\\', '/');
  final root = portable(Directory.current.resolveSymbolicLinksSync());
  final file = File(source).resolveSymbolicLinksSync();
  final path = portable(file);
  // What a suite generates is in a directory of its own, which differs from one
  // run to the next, so only its name and its text tell it from others.
  final name =
      path.startsWith('$root/') && !path.startsWith('$root/.dart_tool/')
      ? path.substring(root.length + 1)
      : path.split('/').last;
  // A generated program can name a library of the checkout by its URI.
  final text = File(file)
      .readAsStringSync()
      .replaceAll(Directory.current.uri.toString(), 'checkout:/');
  final key = hexOf(
    sha256(utf8.encode(jsonEncode([target.label, ...request, name, text]))),
  );
  final kept = Directory('$store/$key');
  final found = kept.existsSync();
  if (!preparing) {
    Directory(store).createSync(recursive: true);
    File('$store/used').writeAsStringSync(
      '${found ? 'kept' : 'compiled'} $name\n',
      mode: FileMode.append,
      flush: true,
    );
  }
  if (found) {
    for (final (i, output) in outputs.indexed) {
      final saved = File('${kept.path}/$i');
      if (saved.existsSync()) writeProgram(saved.readAsBytesSync(), output);
    }
    return;
  }
  await make();
  if (!preparing) return;
  Directory(store).createSync(recursive: true);
  final staged = Directory(store).createTempSync('staged-');
  for (final (i, output) in outputs.indexed) {
    if (File(output).existsSync()) File(output).copySync('${staged.path}/$i');
  }
  try {
    staged.renameSync(kept.path);
  } on FileSystemException {
    // Another suite kept the same build first.
    staged.deleteSync(recursive: true);
  }
}

/// The libraries of this checkout.
final libraries = StandardLibraries.read(Directory.current.uri);
Sources? _fixtures;

/// Share library analysis for the lifetime of a suite of immutable programs.
void setUpFixtures() {
  _fixtures = _sourcesAt(Directory.current.resolveSymbolicLinksSync());
}

Sources _sourcesAt(String root) => Sources(
  root,
  libraries,
  packages: Directory.current.uri
      .resolve('.dart_tool/package_config.json')
      .toFilePath(),
);

/// Builds the program at [path] into a temporary directory.
///
/// Throws [CompileFailure] if the program has an error or is not supported
/// yet.
Future<String> build(String path, {CompileOptions? options}) async {
  final chosen = options ?? CompileOptions(target: target);
  final executable = _temporaryExecutable();
  await keptOutputs(describe(chosen), path, [executable], () async {
    final built = await buildExecutable(
      path,
      libraries,
      chosen,
      program: await _fixtures?.load(File(path).resolveSymbolicLinksSync()),
    );
    writeProgram(built.bytes, executable);
  });
  return executable;
}

/// All that [options] say, to tell one build from another.
List<String> describe(CompileOptions options) => [
  options.target.label,
  '${options.simplifies}',
  '${options.checksAssertions}',
  '${options.collectsAlways}',
  '${options.namesFunctions}',
  '${options.parallel}',
  jsonEncode(options.environment),
];

/// One worker owns a fixed co19 checkout and package configuration.
final class Co19Compiler() {
  Sources? _sources;

  void close() => _sources = null;

  Future<Program> _read(String file) async {
    final sources = _sources ??= _sourcesAt(file);
    try {
      return await sources.load(file);
    } catch (error) {
      // Ordinary diagnostics leave the session usable. A parser crash can
      // leave a partial file that even dispose cannot read.
      if (error is! CompileFailure) _sources = null;
      rethrow;
    }
  }

  Future<String> build(String path) async {
    final file = File(path).resolveSymbolicLinksSync();
    final built = await buildExecutable(
      file,
      libraries,
      CompileOptions(target: target),
      program: await _read(file),
    );
    return _written(built.bytes);
  }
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
  await commandKeeping(path, flags, executable);
  return executable;
}

/// Builds [path] to [output] by the command for [target], which must succeed
/// and say nothing. What is kept serves in its place.
Future<void> commandKeeping(String path, List<String> flags, String output) =>
    keptOutputs(['command', ...flags], path, [output], () async {
      final to = preparing
          ? ['--target=${target.label.replaceAll('_', '-')}']
          : const <String>[];
      expect(await command([path, ...flags, ...to, '-o', output]), (
        code: 0,
        output: '',
        errors: '',
      ));
    });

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

/// Runs [executable] as [runTestProgram] does and expects [result], unless this
/// run is [preparing].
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
  if (preparing) return;
  expect(run, result, reason: reason);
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

/// Collect both streams and stop the child if the test times out. Gives null
/// without starting it when this run is [preparing].
Future<({int exitCode, String stdout, String stderr})?> runTestProgram(
  String executable, {
  List<String> arguments = const [],
  Map<String, String>? environment,
  String? workingDirectory,
}) async {
  if (preparing) return null;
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

/// Runs the `dartc` command with [arguments]: the packaged one that `DARTC`
/// names, or else that of this checkout.
Future<CommandResult> command(List<String> arguments) async {
  if (Platform.environment['DARTC'] case final packaged?) {
    final run = await Process.run(packaged, arguments);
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
