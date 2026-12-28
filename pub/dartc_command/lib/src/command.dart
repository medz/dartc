import 'dart:async';
import 'dart:convert' show jsonEncode, utf8;
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:dartc/compiler_api.dart';
import 'package:dartc_driver/dartc_driver.dart'
    show AssetDemands, AssetFailure, ProgramModules, runBuildHooks;
import 'package:dartc_packages/dartc_packages.dart';
import 'package:dartc_sources/dartc_sources.dart';

import 'build.dart';
import 'options.dart';
import 'tests.dart';
import 'times.dart';
import 'usage.dart';

/// What `tool/build.dart` tells of the version.
const _version = String.fromEnvironment(
  'dartc.version',
  defaultValue: 'from a checkout',
);

/// Does what [arguments] tell, against [libraries], and gives the exit code:
/// 0, 1 if the program has an error, 64 if the command has one, or that of the
/// program that was run.
Future<int> runCommand(
  List<String> arguments,
  StandardLibraries libraries, {
  required StringSink output,
  required StringSink errors,
}) async {
  if (arguments.isEmpty) {
    errors.writeln(usage);
    return 64;
  }
  switch (arguments.first) {
    case '-h' || '--help':
      output.writeln(usage);
      return 0;
    case '--version':
      output.writeln('dartc $_version');
      return 0;
    case 'fetch' when arguments.length > 1:
      final server = Hosted(
        Uri.parse(Platform.environment['PUB_HOSTED_URL'] ?? 'https://pub.dev'),
      );
      try {
        output.writeln(
          await server.fetch(
            arguments[1],
            arguments.elementAtOrNull(2),
            Hosted.cacheOf(Platform.environment),
          ),
        );
        return 0;
      } on Exception catch (failure) {
        errors.writeln(failure);
        return 1;
      } finally {
        server.close();
      }
  }
  var writesJson = false;
  try {
    final given = Arguments(arguments);
    if (given.wantsHelp) {
      output.writeln(usageOf(given.command));
      return 0;
    }
    writesJson = given.writesJson;
    return await _do(CommandOptions(given), libraries, output, errors);
  } on UsageError catch (error) {
    errors.writeln(error.message);
    return 64;
  } on Exception catch (failure) {
    // A problem of the program, its assets or its files, which tells itself.
    errors.writeln(switch (failure) {
      _ when writesJson => _dataOf(failure),
      CompileFailure() => failure.describe(Directory.current.path),
      _ => failure,
    });
    return 1;
  }
}

Future<int> _do(
  CommandOptions options,
  StandardLibraries libraries,
  StringSink output,
  StringSink errors,
) async {
  switch (options.command) {
    case .check:
      final declared = options.compile.define;
      Program.load(options.source, libraries, declared: declared);
      return 0;
    case .run:
      return _run(options, libraries, output);
    case .test:
      return runTests(options, output, () async {
        await _writeExecutable(options, libraries, output, null);
      });
    case .build:
      final times = options.reportsTimes ? Times() : null;
      if (options.kind case final kind?) {
        await _writeLibrary(options, kind, libraries, times);
      } else {
        await _writeExecutable(options, libraries, output, null, times);
      }
      if (times != null) errors.write(times.finish());
      return 0;
  }
}

/// What tools read of [failure]: an object of JSON on each line.
String _dataOf(Exception failure) {
  if (failure is! CompileFailure) {
    return '{"message":${jsonEncode('$failure')}}';
  }
  final lines = StringBuffer();
  for (final problem in failure.problems) {
    if (lines.isNotEmpty) lines.writeln();
    lines.write(
      '{"path":${jsonEncode(problem.path)},"line":${problem.line},'
      '"column":${problem.column},"length":${problem.length},'
      '"message":${jsonEncode(problem.message)},'
      '"text":${jsonEncode(problem.text)}}',
    );
  }
  return '$lines';
}

/// Builds the program for a moment and gives its exit code.
Future<int> _run(
  CommandOptions options,
  StandardLibraries libraries,
  StringSink output,
) async {
  Directory? directory;
  Process? process;
  ProcessSignal? early;
  // A terminal interrupts the program too, which decides what to do. dartc
  // waits for it. What only asks dartc to end is handed on, and so is what
  // comes before the program is there.
  void heed(ProcessSignal signal) {
    if (process == null) {
      early ??= signal;
    } else if (signal == .sigterm) {
      process.kill();
    }
  }

  StreamSubscription<ProcessSignal>? interrupts, ends;
  try {
    // An interrupt while dartc compiles ends it, as there is nothing to delete.
    final program = await _writeExecutable(options, libraries, output, () {
      interrupts = ProcessSignal.sigint.watch().listen(heed);
      if (!Platform.isWindows) {
        ends = ProcessSignal.sigterm.watch().listen(heed);
      }
      final made = directory = Directory.systemTemp.createTempSync(
        'dartc-run-',
      );
      final file = Uri.file(options.source).pathSegments.last;
      final name = file.endsWith('.dart')
          ? file.substring(0, file.length - '.dart'.length)
          : file;
      return '${made.path}/$name${Platform.isWindows ? '.exe' : ''}';
    });
    final started = process = await Process.start(
      program,
      options.arguments,
      environment: options.environment,
      mode: .inheritStdio,
    );
    if (early case final signal?) started.kill(signal);
    final code = await started.exitCode;
    // As shells tell of a signal that ended a program.
    return code < 0 && !Platform.isWindows ? 128 - code : code;
  } finally {
    if (directory case final made?) await _delete(made);
    await interrupts?.cancel();
    await ends?.cancel();
  }
}

/// Deletes [directory], if that is possible: the program may have done it, and
/// its exit code tells more. Windows refuses it for a moment after a program has
/// ended, and longer if another one looks at its file.
Future<void> _delete(Directory directory) async {
  for (var i = 0; i < (Platform.isWindows ? 20 : 1); i++) {
    try {
      return directory.deleteSync(recursive: true);
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

/// Builds the program that [options] ask for and gives its path. If that is
/// what [place] tells, the program is made in memory first.
Future<String> _writeExecutable(
  CommandOptions options,
  StandardLibraries libraries,
  StringSink output,
  String Function()? place, [
  Times? times,
]) async {
  final compile = options.compile, target = compile.target.label;
  final hooks = options.runsHooks
      ? await runBuildHooks(
          options.source,
          target,
          options.supplies,
          (source, packages, executable) =>
              _compileHooks(source, packages, executable, libraries, compile),
          threads: compile.threads,
          isTest: options.command == .test,
        )
      : null;
  times?.end('run build hooks');
  final demands = AssetDemands(hooks?.supplies ?? options.supplies);
  final image = await buildExecutable(
    options.source,
    libraries,
    compile,
    assets: demands,
    splits: options.splits,
    tracesErrors: options.command != .build,
    times: times,
  );
  final String path;
  final Future<void> Function() write;
  if (place == null) {
    path = options.output;
    write = () => writeExecutable(image.stream, path);
  } else {
    final bytes = BytesBuilder(copy: false);
    await image.stream.forEach(bytes.add);
    path = place();
    write = () async =>
        writeOutput(bytes.takeBytes(), path, isExecutable: true);
  }
  final assets = demands.assemble(target);
  await assets.placeBeside(path, write);
  if (image.modules case final modules?) {
    _writeModules(modules, '$path.features');
  }
  times?.end('optimize and write');
  if (options.reportsAssets) {
    [...?hooks?.report, ...assets.report].forEach(output.writeln);
  }
  return path;
}

/// Writes the files that a split program looks for in [directory].
void _writeModules(ProgramModules modules, String directory) {
  final ProgramModules(:files, :manifest) = modules;
  for (final MapEntry(key: name, value: bytes) in {
    ...files,
    'manifest.json': utf8.encode('$manifest\n'),
  }.entries) {
    writeOutput(bytes, '$directory/$name', isExecutable: false);
  }
}

/// Builds the program of the build hooks for this machine, where it runs, and
/// gives the files that each hook reaches.
Future<Map<String, List<String>>> _compileHooks(
  String source,
  String packages,
  String executable,
  StandardLibraries libraries,
  CompileOptions program,
) async {
  final sources = <String, List<String>>{};
  final image = await buildExecutable(
    source,
    libraries,
    CompileOptions(
      target:
          hostTarget ??
          (throw AssetFailure('dartc builds no programs for this machine.')),
      threads: program.threads,
    ),
    packages: packages,
    sources: sources,
  );
  await writeExecutable(image.stream, executable);
  return sources;
}

Future<void> _writeLibrary(
  CommandOptions options,
  LibraryKind kind,
  StandardLibraries libraries,
  Times? times,
) async {
  final (:bytes, :header, :linkedNames) = await buildLibrary(
    options.source,
    kind,
    libraries,
    options.compile,
    name: options.output,
    installName: options.installName,
    times: times,
  );
  if (options.header case final path?) {
    writeOutput(utf8.encode(header), path, isExecutable: false);
  }
  writeLibrary(bytes, linkedNames, options.output, kind);
  times?.end('optimize and write');
}
