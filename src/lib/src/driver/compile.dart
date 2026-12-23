import 'dart:typed_data';

import 'package:analyzer/dart/element/element.dart'
    show TopLevelFunctionElement;
import 'package:dartc/compiler_api.dart'
    show CompileOptions, LibraryKind, Optimization, Target;
import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/lower.dart';
import 'package:dartc_compiler/optimize.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_compiler/translate.dart';
import 'package:dartc_driver/dartc_driver.dart'
    show
        AssetDemands,
        CommandImage,
        EmitCommand,
        ObjectPlan,
        Program,
        SsaCodeContract,
        SsaObjectContract,
        SsaRefusal,
        checkOutput,
        linkNativeExecutable,
        readCInterface,
        writeLinkedNames,
        writeNativeLibrary;

export 'package:dartc_driver/dartc_driver.dart'
    show
        AssetDemands,
        AssetFailure,
        CodeSupply,
        Program,
        Sources,
        SsaVerificationError,
        parseAssets,
        runBuildHooks;

/// The compiler that built all of an output: `pub/`, or the one in `src/`.
enum Backend() {
  ssa,
  legacy;

  /// `pub/` builds everything unless it refused [fallback].
  factory of(SourceProblem? fallback) => fallback == null ? .ssa : .legacy;
}

/// The targets that `src/` builds for. Later ones have `pub/` alone.
const legacyTargets = {Target.macosArm64, Target.linuxArm64, Target.linuxX64};

typedef SsaExecutableContract = SsaCodeContract;

final class ExecutableBuild(
  final CommandImage image, [
  final SourceProblem? fallback,
]) {
  Backend get backend => .of(fallback);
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

/// Builds the executable and identifies its backend.
/// Records the code assets that the executable references in [assets], and
/// the program's files outside the SDK in [sources]. Resolves packages with
/// the package configuration file [packages]. A caller that builds many
/// programs gives each as [program], loaded against the same libraries, and
/// the files as `src/` reads them in [snapshot].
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
  Program? program,
  SourceSnapshot? snapshot,
}) async {
  final identifier = Uri.file(path).pathSegments.last;

  // Its frame ends before the code is emitted, and the analysis with it.
  Future<EmitCommand> select() async {
    final source = program ?? await _load(path, sdk, packages);
    sources?.addAll(source.paths);
    final entry = source.library.entryPoint;
    return _plan(
      source,
      options,
      entry: entry,
      verifiesSsa: verifiesSsa,
    ).command(
      identifier: identifier,
      namesFunctions: options.namesFunctions,
      assets: AssetDemands.checked(assets, sdk.assets, options.target.label),
      contract: contract,
    );
  }

  final SourceProblem problem;
  try {
    checkOutput(options.target, null);
    final emit = await select();
    return await Future.microtask(emit).then(ExecutableBuild.new);
  } on SsaRefusal catch (refusal) {
    final strict =
        onlySsa || contract != null || !legacyTargets.contains(options.target);
    problem = _refused(refusal, path, 'executable', strict: strict);
  }
  final module = translateProgram(
    await snapshot?.load(path) ??
        await loadProgram(path, sdk: sdk, packages: packages),
    target: options.target,
    checksAssertions: options.checksAssertions,
    assets: AssetDemands.checked(assets, sdk.assets, options.target.label),
  );
  return Future.microtask(
    () => _link(module, options, identifier, assets, problem),
  );
}

Future<Program> _load(String path, SdkSources sdk, [String? packages]) =>
    Program.load(
      path,
      sdk.standard,
      packages: packages,
      declared: sdk.declared,
    );

/// Why `pub/` refused, unless [strict] requires it to build everything.
SourceProblem _refused(
  SsaRefusal refusal,
  String path,
  String output, {
  required bool strict,
}) {
  final reason = _problem(refusal, path);
  if (strict) {
    throw CompileFailure([reason.because('this $output requires SSA')]);
  }
  return reason;
}

SourceProblem _problem(SsaRefusal refusal, String path) => SourceProblem(
  refusal.position?.path ?? path,
  refusal.position?.line ?? 1,
  refusal.position?.column ?? 1,
  'Not supported yet: ${refusal.reason}.',
);

Future<ExecutableBuild> _link(
  HirModule module,
  CompileOptions options,
  String identifier,
  AssetDemands? assets,
  SourceProblem fallback,
) async {
  final image = linkNativeExecutable(
    await _emit(module, options),
    options.target,
    entry: entrySymbol,
    identifier: identifier,
    namesFunctions: options.namesFunctions,
    assets: assets,
  );
  return ExecutableBuild(image, fallback);
}

ObjectPlan _plan(
  Program program,
  CompileOptions options, {
  TopLevelFunctionElement? entry,
  bool? verifiesSsa,
}) => ObjectPlan(
  program.units,
  target: options.target,
  simplifies: options.optimizations.contains(Optimization.simplifyMir),
  parallel: (
    resident: options.parallel.resident,
    maximum: options.parallel.maximum,
  ),
  entry: entry,
  standard: program.standard,
  verifiesSsa: verifiesSsa,
  checksAssertions: options.checksAssertions,
  collectsAlways: options.collectsAlways,
);

/// A library, its C header, the import library that linkers need for one of
/// Windows and which compiler built its code.
typedef LibraryBuild = ({
  Uint8List bytes,
  String header,
  Uint8List? linkedNames,
  Backend backend,
  SourceProblem? fallback,
});

/// Compiles [path] with [sdk] and emits its library and C header.
///
/// [name] is what the file will be called. On macOS, programs load a shared
/// library from where that is, unless [installName] specifies its install name.
///
/// Throws [CompileFailure] if the library has an error or is not supported yet,
/// or [onlySsa] and `pub/` does not build all of it.
Future<LibraryBuild> buildLibrary(
  String path,
  LibraryKind kind,
  SdkSources sdk, {
  required String name,
  String? installName,
  required CompileOptions options,
  bool onlySsa = false,
  SsaObjectContract? ssaContract,
}) async {
  LibraryBuild write(
    NativeObject code,
    String header, [
    SourceProblem? problem,
  ]) => (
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
    backend: .of(problem),
    fallback: problem,
  );

  final SourceProblem problem;
  try {
    checkOutput(options.target, kind);
    final source = await _load(path, sdk);
    final api = readCInterface(source, options.target);
    return write(
      await _plan(source, options).library(api.entries, contract: ssaContract),
      api.header,
    );
  } on SsaRefusal catch (refusal) {
    final strict =
        onlySsa ||
        ssaContract != null ||
        !legacyTargets.contains(options.target);
    problem = _refused(refusal, path, 'library', strict: strict);
  }
  final program = await loadProgram(path, sdk: sdk);
  final api = libraryInterface(program, options.target);
  final module = translateExports(
    program,
    api.entries,
    target: options.target,
    checksAssertions: options.checksAssertions,
  );
  return Future.microtask(
    () async => write(await _emit(module, options), api.header, problem),
  );
}

Future<NativeObject> _emit(HirModule module, CompileOptions options) {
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
  );
}
