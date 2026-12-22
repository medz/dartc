import 'dart:io';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_driver/dartc_driver.dart'
    show AssetDemands, AssetFailure, runBuildHooks;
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
              _compileHook(source, packages, executable, libraries, compile),
          parallel: '${compile.parallel}',
        )
      : null;
  final demands = AssetDemands(hooks?.supplies ?? options.supplies);
  final image = await buildExecutable(
    options.source,
    libraries,
    compile,
    assets: demands,
  );
  final assets = demands.assemble(target);
  await assets.placeBeside(
    options.output,
    () => writeExecutable(image.stream, options.output),
  );
  if (options.reportsAssets) {
    [...?hooks?.report, ...assets.report].forEach(output.writeln);
  }
}

/// Builds a build hook for this machine, where it runs, and gives the files
/// it read.
Future<({Iterable<String> files, String backend})> _compileHook(
  String source,
  String packages,
  String executable,
  StandardLibraries libraries,
  CompileOptions program,
) async {
  final sources = <String>{};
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
  return (files: sources, backend: 'ssa');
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
  if (options.header case final path?) File(path).writeAsStringSync(header);
  writeOutput(bytes, options.output, isExecutable: kind == .shared);
  if (linkedNames != null) {
    final name = options.output.replaceFirst(
      RegExp(r'(\.dll)?$', caseSensitive: false),
      '.lib',
    );
    writeOutput(linkedNames, name, isExecutable: false);
  }
}
