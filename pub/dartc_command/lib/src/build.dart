import 'dart:typed_data';

import 'package:dartc/compiler.dart';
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

import 'times.dart';

/// Compiles the program at [path], with the package configuration file
/// [packages] if given.
///
/// Records the code assets that its code references in [assets], in [files]
/// the files outside the SDK that it was read from, and in [sources] the files outside the SDK that each library which it imports
/// reaches, by its own.
/// Tests have programs collect before every allocation, with [collectsAlways].
/// Throws [CompileFailure] if it has an error or is not supported yet.
Future<CommandImage> buildExecutable(
  String path,
  StandardLibraries libraries,
  CompileOptions options, {
  AssetDemands? assets,
  String? packages,
  Map<String, List<String>>? sources,
  List<String>? files,
  bool splits = false,
  bool tracesErrors = false,
  String? linesRoot,
  bool collectsAlways = false,
  Times? times,
}) async {
  // Its frame ends before the functions are selected, and the analysis with it.
  Future<ObjectPlan> read() async {
    checkOutput(options.target, null);
    final program = Program.load(
      path,
      libraries,
      packages: packages,
      declared: options.define,
      tracesLines: tracesErrors,
    );
    sources?.addAll(program.imported);
    files?.addAll(program.paths);
    times?.end('read and check');
    final plan = _plan(
      options,
      splits: splits,
      tracesErrors: tracesErrors,
      linesRoot: linesRoot,
      collectsAlways: collectsAlways,
    );
    await plan.readCommand(program, assets);
    times?.end('translate');
    return plan;
  }

  final emit = await _reported(path, () async {
    final plan = await read();
    final emit = plan.command(
      identifier: Uri.file(path).pathSegments.last,
      namesFunctions: options.symbols,
      assets: assets,
    );
    times?.end('select functions');
    return emit;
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
  bool collectsAlways = false,
  Times? times,
}) => _reported(path, () async {
  checkOutput(options.target, kind);
  final (plan, header) = await _readLibrary(
    path,
    libraries,
    options,
    times,
    collectsAlways: collectsAlways,
  );
  final code = await plan.library(isShared: kind == .shared);
  if (!options.libc &&
      options.target.system == .linux &&
      code.externals.isNotEmpty) {
    throw CompileFailure([
      SourceProblem(
        path,
        1,
        1,
        'the library needs the C library of the system, which --no-libc '
        'excludes, for ${code.externals.join(', ')}',
      ),
    ]);
  }
  return (
    bytes: writeNativeLibrary(
      code,
      options.target,
      kind,
      name: name,
      installName: installName,
      namesFunctions: options.symbols,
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
  Times? times, {
  required bool collectsAlways,
}) async {
  // The threads of C share what a library has, so it starts no isolates.
  final declared = {'dartc.isolates': 'false', ...options.define};
  final program = Program.load(path, libraries, declared: declared);
  times?.end('read and check');
  final plan = _plan(options, isLibrary: true, collectsAlways: collectsAlways),
      header = await plan.readLibrary(program);
  times?.end('translate');
  return (plan, header);
}

ObjectPlan _plan(
  CompileOptions options, {
  bool isLibrary = false,
  bool splits = false,
  bool tracesErrors = false,
  String? linesRoot,
  required bool collectsAlways,
}) => ObjectPlan(
  target: options.target,
  simplifies: options.optimize,
  threads: options.threads,
  checksAssertions: options.enableAsserts,
  collectsAlways: collectsAlways,
  isolatePerThread: isLibrary && options.isolatePerThread,
  tracesErrors: tracesErrors,
  linesRoot: linesRoot,
  tellsPlaces: options.define.containsKey('dartc.addresses'),
  splits: splits,
  usesCLibrary: options.libc,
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
        'not supported yet: ${refusal.reason}',
      ),
    ]);
  }
}
