import 'dart:typed_data';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_driver/dartc_driver.dart'
    show
        AssetDemands,
        CommandImage,
        ObjectPlan,
        Refusal,
        checkOutput,
        readCInterface,
        writeLinkedNames,
        writeNativeLibrary;
import 'package:dartc_sources/dartc_sources.dart';

/// Compiles the program at [path], with the package configuration file
/// [packages] if given.
///
/// Records the code assets that its code references in [assets], and in
/// [sources] the files outside the SDK that each library which it imports
/// reaches, by its own. A caller that builds many programs
/// gives each as [program], loaded against the same libraries.
/// Throws [CompileFailure] if it has an error or is not supported yet.
Future<CommandImage> buildExecutable(
  String path,
  StandardLibraries libraries,
  CompileOptions options, {
  AssetDemands? assets,
  String? packages,
  Map<String, List<String>>? sources,
  Program? program,
  bool splits = false,
}) async {
  // Its frame ends before the functions are selected, and the analysis with it.
  Future<ObjectPlan> read() async {
    checkOutput(options.target, null);
    final source =
        program ??
        await Program.load(
          path,
          libraries,
          packages: packages,
          declared: options.environment,
        );
    sources?.addAll(source.imported);
    final entry = source.library.entryPoint;
    if (entry == null) throw Refusal('no entry point');
    final plan = _plan(options, splits: splits);
    await plan.readCommand(source.units, entry, standard: source.standard);
    if (program == null) await source.close();
    return plan;
  }

  final emit = await _reported(path, () async {
    final plan = await read();
    return plan.command(
      identifier: Uri.file(path).pathSegments.last,
      namesFunctions: options.namesFunctions,
      assets: assets,
    );
  });
  return emit();
}

/// Compiles the functions that the library at [path] exports, and declares
/// them for C.
///
/// [name] is what the file will be called. Programs load a macOS library
/// from there, unless [installName] names another place. For a system whose
/// linkers do not read shared libraries, `linkedNames` is what they need.
/// Throws [CompileFailure] if it has an error or is not supported yet.
Future<({Uint8List bytes, String header, Uint8List? linkedNames})> buildLibrary(
  String path,
  LibraryKind kind,
  StandardLibraries libraries,
  CompileOptions options, {
  required String name,
  String? installName,
}) => _reported(path, () async {
  checkOutput(options.target, kind);
  final program = await Program.load(
    path,
    libraries,
    declared: options.environment,
  );
  final (:entries, :header) = readCInterface(program, options.target);
  final plan = _plan(options);
  await plan.readLibrary(program.units, entries, standard: program.standard);
  await program.close();
  final code = await plan.library();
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

ObjectPlan _plan(CompileOptions options, {bool splits = false}) => ObjectPlan(
  target: options.target,
  simplifies: options.simplifies,
  parallel: (
    resident: options.parallel.resident,
    maximum: options.parallel.maximum,
  ),
  checksAssertions: options.checksAssertions,
  collectsAlways: options.collectsAlways,
  splits: splits,
);

/// What [build] gives. A refusal without a place concerns all of [path].
Future<T> _reported<T>(String path, Future<T> Function() build) async {
  try {
    return await build();
  } on Refusal catch (refusal) {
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
