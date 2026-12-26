import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:dartc/compiler_api.dart';
import 'package:dartc_driver/dartc_driver.dart'
    show AssetDemands, AssetFailure, ProgramModules, runBuildHooks;
import 'package:dartc_sources/dartc_sources.dart';

import 'build.dart';
import 'options.dart';
import 'times.dart';

/// The programs that dartc started, and what it is told meanwhile.
///
/// A terminal interrupts them too, and they decide what to do. dartc waits for
/// them. What only asks dartc to end is handed on, and so is what comes before
/// a program is there.
final class Programs() {
  final _running = <Process>{};
  ProcessSignal? _early;

  /// Whether dartc was interrupted or asked to end.
  bool isAsked = false;

  void _heed(ProcessSignal signal) {
    isAsked = true;
    if (_running.isEmpty) {
      _early ??= signal;
    } else if (signal == .sigterm) {
      for (final process in _running) {
        process.kill();
      }
    }
  }

  /// The exit code of the program that [start] starts.
  Future<int> run(Future<Process> Function() start) async {
    final process = await start();
    _running.add(process);
    if (_early case final signal?) process.kill(signal);
    final code = await process.exitCode;
    _running.remove(process);
    // As shells tell of a signal that ended a program.
    return code < 0 && !Platform.isWindows ? 128 - code : code;
  }
}

/// Builds the program that [options] ask for, or that of [source], for as long
/// as [use] takes, and gives what that gives. It is called like the source file
/// [name].
Future<int> withProgram(
  CommandOptions options,
  StandardLibraries libraries,
  StringSink output,
  String name,
  Future<int> Function(String path, Programs programs) use, {
  String? source,
}) async {
  final programs = Programs();
  Directory? directory;
  StreamSubscription<ProcessSignal>? interrupts, ends;
  try {
    // An interrupt while dartc compiles ends it, as there is nothing to delete.
    final path = await buildProgram(
      options,
      libraries,
      output,
      source: source,
      place: () {
        interrupts = ProcessSignal.sigint.watch().listen(programs._heed);
        if (!Platform.isWindows) {
          ends = ProcessSignal.sigterm.watch().listen(programs._heed);
        }
        final made = directory = Directory.systemTemp.createTempSync(
          'dartc-run-',
        );
        final base = name.endsWith('.dart')
            ? name.substring(0, name.length - '.dart'.length)
            : name;
        return '${made.path}/$base${Platform.isWindows ? '.exe' : ''}';
      },
    );
    return await use(path, programs);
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

/// Builds the program that [options] ask for, or that of [source], and gives its
/// path. If that is what [place] tells, the program is made in memory first.
Future<String> buildProgram(
  CommandOptions options,
  StandardLibraries libraries,
  StringSink output, {
  String? source,
  String Function()? place,
  Times? times,
}) async {
  source ??= options.source;
  final compile = options.compile, target = compile.target.label;
  final hooks = options.runsHooks
      ? await runBuildHooks(
          source,
          target,
          options.supplies,
          (source, packages, executable) =>
              _compileHooks(source, packages, executable, libraries, compile),
          threads: compile.threads,
        )
      : null;
  times?.end('run build hooks');
  final demands = AssetDemands(hooks?.supplies ?? options.supplies);
  final image = await buildExecutable(
    source,
    libraries,
    compile,
    assets: demands,
    splits: options.splits,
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
