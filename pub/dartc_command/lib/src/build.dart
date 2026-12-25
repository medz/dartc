import 'dart:typed_data';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_driver/dartc_driver.dart'
    show
        AssetDemands,
        CommandImage,
        ObjectPlan,
        Refusal,
        checkOutput,
        writeLinkedNames,
        writeNativeLibrary;
import 'package:dartc_sources/dartc_sources.dart';

/// Compiles the program at [path], with the package configuration file
/// [packages] if given.
///
/// Records the code assets that its code references in [assets], and in
/// [sources] the files outside the SDK that each library which it imports
/// reaches, by its own.
/// Throws [CompileFailure] if it has an error or is not supported yet.
Future<CommandImage> buildExecutable(
  String path,
  StandardLibraries libraries,
  CompileOptions options, {
  AssetDemands? assets,
  String? packages,
  Map<String, List<String>>? sources,
  bool splits = false,
}) async {
  // Its frame ends before the functions are selected, and the analysis with it.
  Future<ObjectPlan> read() async {
    checkOutput(options.target, null);
    final program = Program.load(
      path,
      libraries,
      packages: packages,
      declared: options.environment,
    );
    sources?.addAll(program.imported);
    final plan = _plan(options, splits: splits);
    await plan.readCommand(program);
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
  final (plan, header) = await _readLibrary(path, libraries, options);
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

/// Its frame ends before the code is made, and the analysis with it.
Future<(ObjectPlan, String header)> _readLibrary(
  String path,
  StandardLibraries libraries,
  CompileOptions options,
) async {
  final program = Program.load(path, libraries, declared: options.environment);
  final plan = _plan(options);
  return (plan, await plan.readLibrary(program));
}

ObjectPlan _plan(CompileOptions options, {bool splits = false}) => ObjectPlan(
  target: options.target,
  simplifies: options.simplifies,
  threads: options.threads,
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
