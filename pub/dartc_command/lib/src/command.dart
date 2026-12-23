import 'dart:convert' show utf8;

import 'package:dartc/compiler_api.dart';
import 'package:dartc_driver/dartc_driver.dart'
    show AssetDemands, AssetFailure, ProgramModules, runBuildHooks;
import 'package:dartc_sources/dartc_sources.dart';

import 'build.dart';
import 'options.dart';

/// Compiles as [arguments] tell, against [libraries], and gives the exit code.
Future<int> runCommand(
  List<String> arguments,
  StandardLibraries libraries, {
  required StringSink output,
  required StringSink errors,
}) async {
  if (arguments.contains('-h') || arguments.contains('--help')) {
    output.writeln(usage);
    return 0;
  }
  try {
    final options = CommandOptions(arguments);
    options.kind == null
        ? await _writeExecutable(options, libraries, output)
        : await _writeLibrary(options, options.kind!, libraries);
    return 0;
  } on UsageError catch (error) {
    errors.writeln(error.message);
    return 64;
  } on Exception catch (failure) {
    // A problem of the program, its assets or its files, which tells itself.
    errors.writeln(failure);
    return 1;
  }
}

Future<void> _writeExecutable(
  CommandOptions options,
  StandardLibraries libraries,
  StringSink output,
) async {
  final compile = options.compile, target = compile.target.label;
  final hooks = options.runsHooks
      ? await runBuildHooks(
          options.source,
          target,
          options.supplies,
          (source, packages, executable) =>
              _compileHooks(source, packages, executable, libraries, compile),
          parallel: '${compile.parallel}',
        )
      : null;
  final demands = AssetDemands(hooks?.supplies ?? options.supplies);
  final image = await buildExecutable(
    options.source,
    libraries,
    compile,
    assets: demands,
    splits: options.splits,
  );
  final assets = demands.assemble(target);
  await assets.placeBeside(
    options.output,
    () => writeExecutable(image.stream, options.output),
  );
  if (image.modules case final modules?) {
    _writeModules(modules, '${options.output}.features');
  }
  if (options.reportsAssets) {
    [...?hooks?.report, ...assets.report].forEach(output.writeln);
  }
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
      parallel: program.parallel,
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
) async {
  final (:bytes, :header, :linkedNames) = await buildLibrary(
    options.source,
    kind,
    libraries,
    options.compile,
    name: options.output,
    installName: options.installName,
  );
  if (options.header case final path?) {
    writeOutput(utf8.encode(header), path, isExecutable: false);
  }
  writeLibrary(bytes, linkedNames, options.output, kind);
}
