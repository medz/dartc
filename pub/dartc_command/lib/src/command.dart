import 'dart:async';
import 'dart:convert' show jsonEncode, utf8;
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:dartc/compiler.dart';
import 'package:dartc_driver/dartc_driver.dart'
    show
        AssetDemands,
        AssetFailure,
        HookAssets,
        ProgramModules,
        SystemUse,
        runBuildHooks;
import 'package:dartc_sources/dartc_sources.dart';

import 'build.dart';
import 'create.dart';
import 'entry.dart';
import 'files.dart';
import 'init.dart';
import 'kept.dart';
import 'names.dart';
import 'options.dart';
import 'packages.dart';
import 'symbolize.dart';
import 'tests.dart';
import 'times.dart';
import 'usage.dart';
import 'watch.dart';

/// What `tool/build.dart` tells of the version.
const _version = String.fromEnvironment(
  'dartc.version',
  defaultValue: _ofCheckout,
);
const _ofCheckout = 'from a checkout';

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
    case 'help' when arguments.length == 1:
      output.writeln(usage);
      return 0;
    case '--version':
      output.writeln('dartc $_version');
      return 0;
    case 'help' when arguments.length == 2:
      for (final command in Command.values) {
        if (command.name == arguments[1]) {
          output.writeln(usageOf(command));
          return 0;
        }
      }
      errors.writeln(
        'There is no command "${arguments[1]}".\n'
        'Run "dartc --help" for the commands.',
      );
      return 64;
  }
  var writesJson = false, forProgram = 0;
  try {
    var given = Arguments(arguments);
    forProgram = given.sources.length;
    if (given.wantsHelp) {
      output.writeln(usageOf(given.command));
      return 0;
    }
    final isCreated = given.command == .create;
    if (isCreated ? templateProgram(given) : null case final program?) {
      given = Arguments(['run', program, ...given.sources.skip(1)]);
    }
    if (given.command.isForPackages) {
      await (switch (given.command) {
        .init => initProject,
        .create => copyTemplate,
        _ => changePackages,
      })(given, output);
      return 0;
    }
    if (given.command == .symbolize) return symbolize(given, output, errors);
    writesJson = given.writesJson;
    // Tools read the errors as JSON, and what a program writes is its own.
    final tells = writesJson ? StringBuffer() : errors;
    final options = CommandOptions(given, await Entry.of(given, tells));
    adviseToBuild(arguments, given, tells);
    return await _do(options, libraries, output, errors, writesJson);
  } on Mistaken catch (mistaken) {
    // Options can stand in front of the name.
    final at = arguments.length - forProgram;
    return await runCommand(
      [mistaken.command.name, ...arguments.take(at), ...arguments.skip(at + 1)],
      libraries,
      output: output,
      errors: errors,
    );
  } on UsageError catch (error) {
    errors.writeln(writesJson ? _messageOf(error.message) : error.message);
    return 64;
  } on Exception catch (failure) {
    // A problem of the program, its assets or its files, which tells itself.
    _write(failure, errors, writesJson);
    return 1;
  }
}

void _write(Exception failure, StringSink errors, bool writesJson) =>
    errors.writeln(switch (failure) {
      _ when writesJson => _dataOf(failure),
      CompileFailure() => failure.describe(Directory.current.path),
      _ => failure,
    });

Future<int> _do(
  CommandOptions options,
  StandardLibraries libraries,
  StringSink output,
  StringSink errors,
  bool writesJson,
) async {
  switch (options.command) {
    case .check:
      final declared = options.compile.define;
      Program.load(options.source, libraries, declared: declared);
      if (!writesJson) output.writeln('No errors.');
      return 0;
    case .run when options.watches:
      return Watch(
        options,
        libraries,
        runHooks: (files) => _runHooks(options, libraries, files),
        report: (problem) => _write(problem, errors, writesJson),
        // Tools read the errors alone.
        tells: writesJson ? StringBuffer() : errors,
      ).run();
    case .run:
      return _run(options, libraries, output);
    case .test:
      return runTests(options, output, () async {
        final hooks = await _runHooks(options, libraries);
        await _writeExecutable(options, libraries, hooks, output, null);
      });
    case .build:
      final times = options.reportsTimes ? Times() : null;
      if (options.kind case final kind?) {
        await _writeLibrary(options, kind, libraries, times);
      } else {
        final hooks = await _runHooks(options, libraries);
        times?.end('run build hooks');
        await _writeExecutable(
          options,
          libraries,
          hooks,
          output,
          null,
          times: times,
          notes: errors,
          writesJson: writesJson,
        );
        if (options.choosesOutput) output.writeln('Wrote ${options.output}.');
      }
      if (times != null) errors.write(times.finish());
      return 0;
    case .symbolize ||
        .init ||
        .create ||
        .install ||
        .add ||
        .remove ||
        .update:
      throw StateError('These have no program');
  }
}

/// What tools read of what has no place, told by [text].
String _messageOf(String text) => '{"message":${jsonEncode(text)}}';

/// What tools read of [failure]: an object of JSON on each line.
String _dataOf(Exception failure) {
  if (failure is! CompileFailure) {
    return _messageOf('$failure');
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

/// One line for all [uses] of the C library, at the place of the first, or for
/// tools an object of JSON for each.
String _noteOf(List<SystemUse> uses, {required bool asJson}) {
  if (asJson) {
    return [
      for (final use in uses)
        '{"severity":"note","path":${jsonEncode(use.path)},"line":${use.line},'
            '"column":${use.column},"message":'
            '${jsonEncode('${use.name} needs the C library of the system')}}',
    ].join('\n');
  }
  const most = 6;
  final names = {for (final use in uses) use.name}, first = uses.first;
  final here = '${Directory.current.path}/', path = first.path;
  final file = path.startsWith(here) ? path.substring(here.length) : path;
  final more = names.length > most ? ' and ${names.length - most} more' : '';
  return '$file:${first.line}:${first.column}: note: the program needs the C '
      'library of the system for ${names.take(most).join(', ')}$more';
}

/// Runs the program and gives its exit code. Unless it is kept, it is built,
/// for a moment if it cannot be kept.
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
  void listen() {
    interrupts = ProcessSignal.sigint.watch().listen(heed);
    if (!Platform.isWindows) ends = ProcessSignal.sigterm.watch().listen(heed);
  }

  Kept? kept;
  try {
    final hooks = await _runHooks(options, libraries);
    // Who changes the compiler of a checkout expects another program.
    final canKeep =
        _version != _ofCheckout &&
        options.supplies.isEmpty &&
        (hooks == null || hooks.report.isEmpty);
    kept = canKeep ? Kept.of(options, _version) : null;
    final String program;
    if (kept case final kept? when kept.isFresh) {
      program = kept.program;
      listen();
    } else {
      final isKept = kept?.clear() ?? false, files = <String>[];
      if (isKept && options.entry.package != null && stderr.hasTerminal) {
        stderr.writeln('Compiling ${options.entry.name} once.');
      }
      // An interrupt while dartc compiles ends it, as there is nothing to delete.
      program = await _writeExecutable(options, libraries, hooks, output, () {
        listen();
        if (isKept) return kept!.program;
        final made = directory = Directory.systemTemp.createTempSync(
          'dartc-run-',
        );
        final end = Platform.isWindows ? '.exe' : '';
        return '${made.path}/${options.entry.name}$end';
      }, files: files);
      if (isKept) kept!.keep(files);
    }
    final started = process = await Process.start(
      program,
      options.arguments,
      environment: options.environment,
      mode: .inheritStdio,
    );
    // From here on, another dartc can put another program there.
    kept?.close();
    kept = null;
    if (early case final signal?) started.kill(signal);
    final code = await started.exitCode;
    // As shells tell of a signal that ended a program.
    return code < 0 && !Platform.isWindows ? 128 - code : code;
  } finally {
    kept?.close();
    if (directory case final made?) await deleteSoon(made);
    await interrupts?.cancel();
    await ends?.cancel();
  }
}

/// Runs the build hooks of the program that [options] name, if they allow it.
/// Adds to [files] what they depend on, even if they fail.
Future<HookAssets?> _runHooks(
  CommandOptions options,
  StandardLibraries libraries, [
  Set<String>? files,
]) async {
  if (!options.runsHooks) return null;
  final compile = options.compile;
  return await runBuildHooks(
    options.source,
    compile.target.label,
    options.supplies,
    (source, packages, executable) async {
      final earlier = Earlier();
      try {
        return await _compileHooks(
          source,
          packages,
          executable,
          libraries,
          compile,
          earlier,
        );
      } finally {
        files?.addAll(earlier.paths);
      }
    },
    files: files,
    configuration: options.entry.configuration,
    threads: compile.threads,
    isTest: options.command == .test,
  );
}

/// Builds the program that [options] ask for with what its [hooks] supply, and
/// gives its path. If that is what [place] tells, the program is made in memory
/// first. Adds to [files] those that the program was read from, and tells in
/// [notes] what needs the C library without naming it.
Future<String> _writeExecutable(
  CommandOptions options,
  StandardLibraries libraries,
  HookAssets? hooks,
  StringSink output,
  String Function()? place, {
  List<String>? files,
  Times? times,
  StringSink? notes,
  bool writesJson = false,
}) async {
  final compile = options.compile, target = compile.target.label;
  Uri whole(String path) => Uri.base.resolveUri(Uri.file(path));
  if (options.debugFile case final file?
      when whole(file) == whole(options.output)) {
    throw UsageError('The program and its lines need files of their own.');
  }
  final demands = AssetDemands(hooks?.supplies ?? options.supplies);
  final image = await buildExecutable(
    options.source,
    libraries,
    compile,
    assets: demands,
    packages: options.entry.configuration,
    files: files,
    splits: options.splits,
    tracesErrors: options.command != .build,
    linesRoot: options.debugFile == null ? null : options.root,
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
  if ((options.debugFile, image.debugFile) case (final file?, final bytes?)) {
    writeOutput(bytes, file, isExecutable: false);
  }
  times?.end('optimize and write');
  if (demands.systemUses case final uses when uses.isNotEmpty) {
    notes?.writeln(_noteOf(uses, asJson: writesJson));
  }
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
  Earlier earlier,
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
    earlier: earlier,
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
