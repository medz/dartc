import 'dart:typed_data';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_driver/dartc_driver.dart'
    show
        AssetDemands,
        CommandImage,
        EmitCommand,
        ObjectPlan,
        SsaCodeContract,
        SsaRefusal,
        checkOutput,
        readCInterface,
        writeLinkedNames,
        writeNativeLibrary;
import 'package:dartc_sources/dartc_sources.dart';

/// Compiles the program at [path], with the package configuration file
/// [packages] if given.
///
/// Records the code assets that its code references in [assets], and its
/// files outside the SDK in [sources]. A caller that builds many programs
/// gives each as [program], loaded against the same libraries, and [contract]
/// tells which bodies the code must have.
/// Throws [CompileFailure] if it has an error or is not supported yet.
Future<CommandImage> buildExecutable(
  String path,
  StandardLibraries libraries,
  CompileOptions options, {
  AssetDemands? assets,
  String? packages,
  Set<String>? sources,
  Program? program,
  SsaCodeContract? contract,
  bool splits = false,
}) async {
  // Its frame ends before the code is emitted, and the analysis with it.
  Future<EmitCommand> select() async {
    checkOutput(options.target, null);
    final source =
        program ??
        await Program.load(
          path,
          libraries,
          packages: packages,
          declared: options.environment,
        );
    sources?.addAll(source.paths);
    return _plan(source, options, isExecutable: true, splits: splits).command(
      identifier: Uri.file(path).pathSegments.last,
      namesFunctions: options.namesFunctions,
      assets: assets,
      contract: contract,
    );
  }

  final emit = await _reported(path, select);
  return emit();
}

/// Compiles the functions that the library at [path] exports, and declares
/// them for C.
///
/// [name] is what the file will be called. Programs load a macOS library
/// from there, unless [installName] names another place. For a system whose
/// linkers do not read shared libraries, `linkedNames` is what they need.
/// [contract] tells which bodies the code must have.
/// Throws [CompileFailure] if it has an error or is not supported yet.
Future<({Uint8List bytes, String header, Uint8List? linkedNames})> buildLibrary(
  String path,
  LibraryKind kind,
  StandardLibraries libraries,
  CompileOptions options, {
  required String name,
  String? installName,
  SsaCodeContract? contract,
}) => _reported(path, () async {
  checkOutput(options.target, kind);
  final program = await Program.load(
    path,
    libraries,
    declared: options.environment,
  );
  final (:entries, :header) = readCInterface(program, options.target);
  final code = await _plan(
    program,
    options,
  ).library(entries, contract: contract);
  return (
    bytes: writeNativeLibrary(
      code,
      options.target,
      kind,
      name: name,
      installName: installName,
      namesFunctions: options.namesFunctions,
    ),
    header: header,
    linkedNames: writeLinkedNames(code, options.target, kind, name),
  );
});

ObjectPlan _plan(
  Program program,
  CompileOptions options, {
  bool isExecutable = false,
  bool splits = false,
}) => ObjectPlan(
  program.units,
  target: options.target,
  simplifies: options.optimizations.contains(Optimization.simplifyMir),
  parallel: (
    resident: options.parallel.resident,
    maximum: options.parallel.maximum,
  ),
  standard: program.standard,
  entry: isExecutable ? program.library.entryPoint : null,
  checksAssertions: options.checksAssertions,
  collectsAlways: options.collectsAlways,
  splits: splits,
);

/// What [build] gives. A refusal without a place concerns all of [path].
Future<T> _reported<T>(String path, Future<T> Function() build) async {
  try {
    return await build();
  } on SsaRefusal catch (refusal) {
    final at = refusal.position ?? (path: path, line: 1, column: 1);
    throw CompileFailure([
      SourceProblem(
        at.path,
        at.line,
        at.column,
        'Not supported yet: ${refusal.reason}.',
      ),
    ]);
  }
}
