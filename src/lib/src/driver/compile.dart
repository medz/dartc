import 'dart:typed_data';

import 'package:dartc/compiler_api.dart'
    show CompileOptions, LibraryKind, Optimization;
import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/lower.dart';
import 'package:dartc_compiler/optimize.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_compiler/translate.dart';
import 'package:dartc_driver/dartc_driver.dart'
    show
        CExport,
        linkExecutable,
        writeNativeLibrary,
        ObjectPlan,
        noBridge,
        SsaCodeContract,
        SsaCommandFallback,
        SsaCommandImage,
        AssetDemands,
        SsaObjectContract;

export 'package:dartc_driver/dartc_driver.dart'
    show
        AssetDemands,
        AssetFailure,
        CodeSupply,
        SsaVerificationError,
        assembleAssets,
        parseAssets,
        placements,
        runBuildHooks;

enum ExecutableBackend() {
  ssa,
  mixed,
  legacy,
}

typedef SsaExecutableContract = SsaCodeContract;

/// How many of an executable's functions `pub/` built, of all of them.
typedef Ownership = ({int pub, int all});

typedef ExecutableBuild = ({
  Uint8List bytes,
  ExecutableBackend backend,
  Ownership functions,
  SourceProblem? fallback,
});

/// Compiles the program at [path], which uses [sdk], to an executable.
///
/// Throws [CompileFailure] if the program has an error or is not supported
/// yet.
Future<Uint8List> buildProgram(
  String path,
  SdkSources sdk,
  CompileOptions options,
) async => (await buildExecutable(path, sdk, options)).bytes;

/// Builds and identifies the backend that supplied the executable's code.
///
/// Records the code assets that the executable references in [assets], and
/// the program's files outside the SDK in [sources]. Resolves packages with
/// the package configuration file [packages], if given.
Future<ExecutableBuild> buildExecutable(
  String path,
  SdkSources sdk,
  CompileOptions options, {
  bool requireSsa = false,
  SsaExecutableContract? contract,
  bool? verifiesSsa,
  AssetDemands? assets,
  String? packages,
  Set<String>? sources,
}) async {
  final program = await loadProgram(path, sdk: sdk, packages: packages);
  sources?.addAll([
    for (final library in program.libraries)
      for (final unit in library.units) unit.path,
  ]);
  final required = requireSsa || contract != null;
  if ((!options.ssa || options.target != .macosArm64) && !required) {
    return _executable(program, path, options, wantsSsa: false, assets: assets);
  }
  try {
    return await _executable(
      program,
      path,
      options,
      wantsSsa: true,
      requireSsa: requireSsa,
      contract: contract,
      verifiesSsa: verifiesSsa,
      assets: assets,
    );
  } on CompileFailure catch (failure) {
    // By default, the existing compiler alone builds what SSA refuses.
    if (required || !failure.problems.every(_isUnsupported)) rethrow;
    final legacy = await _executable(
      program,
      path,
      options,
      wantsSsa: false,
      assets: assets,
    );
    return (
      bytes: legacy.bytes,
      backend: legacy.backend,
      functions: legacy.functions,
      fallback: failure.problems.first,
    );
  }
}

bool _isUnsupported(SourceProblem problem) =>
    problem.message.startsWith('Not supported yet: ');

Future<ExecutableBuild> _executable(
  SourceProgram program,
  String path,
  CompileOptions options, {
  required bool wantsSsa,
  bool requireSsa = false,
  SsaExecutableContract? contract,
  bool? verifiesSsa,
  AssetDemands? assets,
}) async {
  final target = options.target;
  final plan = wantsSsa && target == .macosArm64
      ? _plan(program, executable: true, verifiesSsa: verifiesSsa)
      : null;
  final simplifies = options.optimizations.contains(Optimization.simplifyMir);
  final command = await plan?.command(
    identifier: Uri.file(path).pathSegments.last,
    namesFunctions: options.namesFunctions,
    simplifies: simplifies,
    collectsAlways: options.collectsAlways,
    workers: options.workers,
    contract: contract,
  );
  if (command case SsaCommandImage(image: (:final bytes, :final functions))) {
    return (
      bytes: bytes,
      backend: ExecutableBackend.ssa,
      functions: (pub: functions, all: functions),
      fallback: null,
    );
  }
  SourceProblem? problem;
  if (wantsSsa) {
    final refusal = command is SsaCommandFallback
        ? command
        : SsaCommandFallback('SSA executables require macOS ARM64');
    final position = refusal.position;
    problem = SourceProblem(
      position?.path ?? program.main.units.first.path,
      position?.line ?? 1,
      position?.column ?? 1,
      'Not supported yet: ${refusal.reason}.',
    );
    if (requireSsa ||
        (contract != null && (!contract.allowsLegacy || plan == null))) {
      throw CompileFailure([problem.because('this executable requires SSA')]);
    }
  }
  final module = translateProgram(
    program,
    target: target,
    checksAssertions: options.checksAssertions,
    bridge: plan?.bridge ?? noBridge,
    assets: assets,
  );
  var code = _emit(module, options, entry: entrySymbol);
  var backend = ExecutableBackend.legacy;
  var owned = 0;
  if (plan != null) {
    final fragments = await plan.compileBridge(
      code.externals,
      simplifies: simplifies,
      workers: options.workers,
      onBatch: contract?.onBatch,
    );
    contract?.checkBodies(plan, fragments);
    owned = fragments.length;
    if (fragments.isNotEmpty) backend = .mixed;
    code = code.including(fragments);
  }
  return (
    bytes: linkExecutable(
      code,
      target,
      entry: target.system == .macos ? entrySymbol : linuxEntrySymbol,
      identifier: Uri.file(path).pathSegments.last,
      namesFunctions: options.namesFunctions,
    ),
    backend: backend,
    functions: (pub: owned, all: code.functionNames.length),
    fallback: problem,
  );
}

ObjectPlan _plan(
  SourceProgram program, {
  bool executable = false,
  List<CExport<SourceUnit>> exports = const [],
  bool? verifiesSsa,
}) => ObjectPlan(
  [
    for (final library in program.libraries)
      if (!library.element.isInSdk)
        for (final unit in library.units) unit.ast,
  ],
  entry: executable ? program.main.element.entryPoint : null,
  cExports: exports,
  verifiesSsa: verifiesSsa,
  refuseInitializer: (init, message) => throw CompileFailure([
    SourceProblem(init.path, init.line, init.column, message),
  ]),
  sdkUnits: (e) => program.sdk
      .where((l) => l.element.uri == e.uri)
      .expand((l) => l.units.map((u) => u.ast)),
);

/// Compiles the library at [path], which uses [sdk]. Also gives a header of C
/// for the functions that it exports.
///
/// [name] is what the file will be called. On macOS, programs load a shared
/// library from where that is, unless [installName] specifies its install name.
///
/// Throws [CompileFailure] if the library has an error or is not supported yet.
Future<({Uint8List bytes, String header})> buildLibrary(
  String path,
  LibraryKind kind,
  SdkSources sdk, {
  required String name,
  String? installName,
  required CompileOptions options,
  SsaObjectContract? ssaContract,
}) async {
  final program = await loadProgram(path, sdk: sdk);
  if (options.ssa &&
      options.target == .macosArm64 &&
      (kind == .object || kind == .static)) {
    try {
      return await _ssaObject(program, options, ssaContract, kind, name);
    } on CompileFailure catch (failure) {
      // By default, the existing compiler alone builds what SSA refuses.
      if (ssaContract != null || !failure.problems.every(_isUnsupported)) {
        rethrow;
      }
    }
  }
  if (ssaContract != null) {
    throw CompileFailure([
      SourceProblem(
        program.main.units.first.path,
        1,
        1,
        'Not supported yet: SSA builds macOS ARM64 objects and static libraries.',
      ),
    ]);
  }
  final (:module, :header) = translateLibrary(
    program,
    target: options.target,
    checksAssertions: options.checksAssertions,
  );
  final code = _emit(module, options);
  final bytes = writeNativeLibrary(
    code,
    options.target,
    kind,
    name: name,
    installName: installName,
    namesFunctions: options.namesFunctions,
  );
  return (bytes: bytes, header: header);
}

/// A macOS ARM64 object of [program], in which the SSA compiler builds the
/// functions it supports and this compiler the rest, which may call them.
Future<({Uint8List bytes, String header})> _ssaObject(
  SourceProgram program,
  CompileOptions options,
  SsaObjectContract? contract,
  LibraryKind kind,
  String name,
) async {
  final api = libraryInterface(program, options.target);
  final plan = _plan(program, exports: api.entries);
  final simplifies = options.optimizations.contains(Optimization.simplifyMir);
  final object = await plan.library(
    archive: kind == .static ? Uri.file(name).pathSegments.last : null,
    simplifies: simplifies,
    workers: options.workers,
    contract: contract,
  );
  if (object != null) return (bytes: object, header: api.header);
  contract?.beforeLegacyCode();
  final module = translateExports(
    program,
    api.entries,
    target: options.target,
    checksAssertions: options.checksAssertions,
    bridge: plan.bridge,
  );
  final code = _emit(module, options);
  final fragments = await plan.compileBridge(
    code.externals,
    simplifies: simplifies,
    workers: options.workers,
    onBatch: contract?.onBatch,
  );
  contract?.checkBodies(plan, fragments);
  return (
    header: api.header,
    bytes: writeNativeLibrary(
      code.including(fragments),
      options.target,
      kind,
      name: name,
      namesFunctions: options.namesFunctions,
    ),
  );
}

NativeObject _emit(HirModule module, CompileOptions options, {String? entry}) {
  final optimizesLowering = options.optimizations.contains(
    Optimization.foldLir,
  );
  return emitCode(
    lowerProgram(
      optimizeProgram(module, enabled: options.optimizations),
      system: options.target.system,
      collectsAlways: options.collectsAlways,
      foldsLir: optimizesLowering,
      sharesDispatch: optimizesLowering,
    ),
    target: options.target,
    entry: entry,
  );
}
