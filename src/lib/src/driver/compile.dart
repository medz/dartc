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
        ByteImage,
        CommandImage,
        DartLinkage,
        EmitDart,
        CExport,
        linkNativeExecutable,
        writeNativeLibrary,
        ObjectPlan,
        SsaCodeContract,
        SsaCommandFallback,
        SsaCommand,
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

final class ExecutableBuild(
  final ByteImage image, {
  required final ExecutableBackend backend,
  required final Ownership functions,
  final SourceProblem? fallback,
}) {
  Uint8List get bytes => image.bytes;
}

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
/// the package configuration file [packages], unless [program] already holds
/// this entry resolved against the same SDK and packages.
Future<ExecutableBuild> buildExecutable(
  String path,
  SdkSources sdk,
  CompileOptions options, {
  bool onlySsa = false,
  SsaExecutableContract? contract,
  bool? verifiesSsa,
  AssetDemands? assets,
  String? packages,
  Set<String>? sources,
  SourceProgram? program,
}) async {
  program ??= await loadProgram(path, sdk: sdk, packages: packages);
  sources?.addAll([
    for (final library in program.libraries)
      for (final unit in library.units) unit.path,
  ]);
  ExecutableBuild Function() emit;
  try {
    emit = _prepareExecutable(
      program,
      path,
      options,
      onlySsa: onlySsa,
      contract: contract,
      verifiesSsa: verifiesSsa,
      assets: assets,
    );
  } on CompileFailure catch (failure) {
    // By default, the existing compiler alone builds what SSA refuses.
    if (onlySsa ||
        contract != null ||
        !failure.problems.every(_isUnsupported)) {
      rethrow;
    }
    emit = _prepareExecutable(
      program,
      path,
      options,
      assets: assets,
      problem: failure.problems.first,
    );
  }
  // Let the resolver's callbacks return before allocating the machine program.
  return Future.microtask(emit);
}

bool _isUnsupported(SourceProblem problem) =>
    problem.message.startsWith('Not supported yet: ');

ExecutableBuild Function() _prepareExecutable(
  SourceProgram program,
  String path,
  CompileOptions options, {
  SourceProblem? problem,
  bool onlySsa = false,
  SsaExecutableContract? contract,
  bool? verifiesSsa,
  AssetDemands? assets,
}) {
  final target = options.target;
  final plan = problem == null
      ? _plan(program, options, executable: true, verifiesSsa: verifiesSsa)
      : null;
  final command = plan?.command(
    identifier: Uri.file(path).pathSegments.last,
    namesFunctions: options.namesFunctions,
    collectsAlways: options.collectsAlways,
    contract: contract,
  );
  if (command case SsaCommand(:final emit)) {
    return () {
      final CommandImage(:image, :functions) = emit();
      return ExecutableBuild(
        image,
        backend: .ssa,
        functions: (pub: functions, all: functions),
      );
    };
  }
  if (command case SsaCommandFallback refusal) {
    problem = SourceProblem(
      refusal.position?.path ?? program.main.units.first.path,
      refusal.position?.line ?? 1,
      refusal.position?.column ?? 1,
      'Not supported yet: ${refusal.reason}.',
    );
    if (onlySsa || (contract != null && !contract.allowsLegacy)) {
      throw CompileFailure([problem.because('this executable requires SSA')]);
    }
  }
  final linked = plan?.open();
  final module = translateProgram(
    program,
    target: target,
    checksAssertions: options.checksAssertions,
    linked: linked,
    assets: assets,
  );
  final compiler = linked?.emit;
  return () {
    final (object: code, :entry, :owned) = _emit(
      module,
      options,
      compiler: compiler,
      contract: contract,
      entry: entrySymbol,
    );
    return ExecutableBuild(
      linkNativeExecutable(
        code,
        target,
        entry: entry!,
        identifier: Uri.file(path).pathSegments.last,
        namesFunctions: options.namesFunctions,
      ),
      backend: owned == 0 ? ExecutableBackend.legacy : ExecutableBackend.mixed,
      functions: (pub: owned, all: code.functionNames.length),
      fallback: problem,
    );
  };
}

ObjectPlan _plan(
  SourceProgram program,
  CompileOptions options, {
  bool executable = false,
  List<CExport<SourceUnit>> exports = const [],
  bool? verifiesSsa,
}) => ObjectPlan(
  [
    for (final library in program.libraries)
      if (!library.element.isInSdk)
        for (final unit in library.units) unit.ast,
  ],
  target: options.target,
  simplifies: options.optimizations.contains(Optimization.simplifyMir),
  parallel: (
    resident: options.parallel.resident,
    maximum: options.parallel.maximum,
  ),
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

typedef _LibraryBuild = ({Uint8List bytes, String header});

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
  if (kind == .object || kind == .static) {
    _LibraryBuild Function()? emit;
    try {
      emit = _prepareObject(program, options, ssaContract, kind, name);
    } on CompileFailure catch (failure) {
      // By default, the existing compiler alone builds what SSA refuses.
      if (ssaContract != null || !failure.problems.every(_isUnsupported)) {
        rethrow;
      }
    }
    if (emit != null) return Future.microtask(emit);
  }
  if (ssaContract != null) {
    throw CompileFailure([
      SourceProblem(
        program.main.units.first.path,
        1,
        1,
        'Not supported yet: SSA builds objects and static libraries.',
      ),
    ]);
  }
  final (:module, :header) = translateLibrary(
    program,
    target: options.target,
    checksAssertions: options.checksAssertions,
  );
  return Future.microtask(
    () => (
      bytes: writeNativeLibrary(
        _emit(module, options).object,
        options.target,
        kind,
        name: name,
        installName: installName,
        namesFunctions: options.namesFunctions,
      ),
      header: header,
    ),
  );
}

/// An object of [program], in which the SSA compiler builds the
/// functions it supports and this compiler the rest, which may call them.
_LibraryBuild Function() _prepareObject(
  SourceProgram program,
  CompileOptions options,
  SsaObjectContract? contract,
  LibraryKind kind,
  String name,
) {
  final api = libraryInterface(program, options.target);
  final plan = _plan(program, options, exports: api.entries);
  final header = api.header;
  _LibraryBuild write(NativeObject object) => (
    header: header,
    bytes: writeNativeLibrary(
      object,
      options.target,
      kind,
      name: name,
      namesFunctions: options.namesFunctions,
    ),
  );
  final object = plan.library(contract: contract);
  if (object != null) return () => write(object);
  contract?.beforeLegacyCode();
  final linked = plan.open();
  final module = translateExports(
    program,
    api.entries,
    target: options.target,
    checksAssertions: options.checksAssertions,
    linked: linked,
  );
  final compiler = linked.emit;
  return () => write(
    _emit(module, options, compiler: compiler, contract: contract).object,
  );
}

EmittedCode _emit(
  HirModule module,
  CompileOptions options, {
  EmitDart? compiler,
  SsaCodeContract? contract,
  String? entry,
}) {
  final optimizesLowering = options.optimizations.contains(
    Optimization.foldLir,
  );
  return emitCode(
    lowerProgram(
      optimizeProgram(module, enabled: options.optimizations),
      target: options.target,
      collectsAlways: options.collectsAlways,
      foldsLir: optimizesLowering,
      sharesDispatch: optimizesLowering,
    ),
    target: options.target,
    compiler: compiler,
    contract: contract,
    entry: entry,
  );
}
