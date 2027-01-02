import 'dart:typed_data';

import 'package:dartc/compiler.dart';
import 'package:dartc_driver/dartc_driver.dart'
    show
        AssetDemands,
        CommandBuilder,
        CommandImage,
        EmitCommand,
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
/// Even if it throws, [earlier] has what it was read from.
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
  Earlier? earlier,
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
      declared: _declared(options),
      tracesLines: tracesErrors,
      earlier: earlier,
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
    await plan.readCommand(program, assets: assets);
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

/// Compiles the program at [path] each time that its source changes, in less
/// time than [buildExecutable], and to a slower program.
final class Rebuilds(
  final String path,
  final StandardLibraries _libraries,
  final CompileOptions _options, {
  final String? _packages,
  final bool _collectsAlways = false,

  /// The directory for files of its own, which nobody else may change.
  final String? _place,
}) {
  final _earlier = Earlier();
  late final _builder = CommandBuilder(
    () => _plan(
      _options,
      simplifies: false,
      tracesErrors: true,
      collectsAlways: _collectsAlways,
    ),
    place: _place,
  );

  /// The files outside the SDK that decide what the last program is or which
  /// errors it has, also those that are missing.
  Set<String> get files => {path, ..._earlier.paths};

  /// Whether the last build started from nothing, as the next does not.
  bool get isAnew => _builder.isAnew;

  /// Whether the files still are those of the last build that started from
  /// nothing.
  bool get lasts => _builder.lasts;

  /// Tells where the files are now.
  void moveTo(String place) => _builder.moveTo(place);

  /// Compiles the program as it is now.
  Future<CommandImage> build({AssetDemands? assets}) async {
    // Its frame ends before the code is made, and the analysis with it.
    Future<EmitCommand> read() {
      final program = Program.load(
        path,
        _libraries,
        packages: _packages,
        declared: _declared(_options),
        tracesLines: true,
        earlier: _earlier,
      );
      return _builder.read(
        program,
        identifier: Uri.file(path).pathSegments.last,
        namesFunctions: _options.symbols,
        assets: assets,
      );
    }

    final emit = await _reported(path, read);
    return await _reported(path, emit);
  }

  /// Gives back the memory that the last build needed and the next does not.
  void rest() => _builder.rest();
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
  final declared = {'dartc.isolates': 'false', ..._declared(options)};
  final program = Program.load(path, libraries, declared: declared);
  times?.end('read and check');
  final plan = _plan(options, isLibrary: true, collectsAlways: collectsAlways),
      header = await plan.readLibrary(program);
  times?.end('translate');
  return (plan, header);
}

/// What the program is told of its environment. The libraries import what
/// differs between processors by it.
Map<String, String> _declared(CompileOptions options) => {
  ...options.define,
  if (options.target.architecture == .arm64) 'dartc.arm64': 'true',
};

ObjectPlan _plan(
  CompileOptions options, {
  bool? simplifies,
  bool isLibrary = false,
  bool splits = false,
  bool tracesErrors = false,
  String? linesRoot,
  required bool collectsAlways,
}) => ObjectPlan(
  target: options.target,
  simplifies: simplifies ?? options.optimize,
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
