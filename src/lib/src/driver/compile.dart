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
        AssetDemands,
        CommandImage,
        EmitCommand,
        ObjectPlan,
        SsaCodeContract,
        SsaObjectContract,
        SsaRefusal,
        linkNativeExecutable,
        writeNativeLibrary;

export 'package:dartc_driver/dartc_driver.dart'
    show
        AssetDemands,
        AssetFailure,
        CodeSupply,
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
  final identifier = Uri.file(path).pathSegments.last;
  EmitCommand? emit;
  SourceProblem? problem;

  Future<bool> needsRuntime(SourceProgram source) async {
    sources?.addAll(source.libraries.expand((l) => l.units.map((u) => u.path)));
    final plan = _plan(
      source,
      options,
      executable: true,
      verifiesSsa: verifiesSsa,
    );
    try {
      emit = await plan.command(
        identifier: identifier,
        namesFunctions: options.namesFunctions,
        assets: AssetDemands.checked(assets, sdk.assets, options.target.label),
        contract: contract,
      );
      return false;
    } on SsaRefusal catch (refusal) {
      problem = _refused(
        refusal,
        source.main.units.first.path,
        'executable',
        strict: onlySsa || contract != null,
      );
      return true;
    }
  }

  if (program == null) {
    program = await loadProgram(
      path,
      sdk: sdk,
      packages: packages,
      needsRuntime: needsRuntime,
    );
  } else {
    await needsRuntime(program);
  }
  if (emit case final command?) {
    return Future.microtask(command).then(ExecutableBuild.new);
  }
  final module = translateProgram(
    program,
    target: options.target,
    checksAssertions: options.checksAssertions,
    assets: assets,
  );
  program = null;
  return Future.microtask(
    () => _link(module, options, identifier, assets, problem!),
  );
}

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
  SourceProgram program,
  CompileOptions options, {
  bool executable = false,
  bool? verifiesSsa,
}) => ObjectPlan(
  program.libraries.expand((library) => library.units.map((unit) => unit.ast)),
  target: options.target,
  simplifies: options.optimizations.contains(Optimization.simplifyMir),
  parallel: (
    resident: options.parallel.resident,
    maximum: options.parallel.maximum,
  ),
  entry: executable ? program.main.element.entryPoint : null,
  verifiesSsa: verifiesSsa,
  collectsAlways: options.collectsAlways,
);

/// A library, its C header and which compiler built its code.
typedef LibraryBuild = ({
  Uint8List bytes,
  String header,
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
  NativeObject? object;
  SourceProblem? problem;
  late final LibraryInterface api;
  LibraryBuild write(NativeObject code) => (
    bytes: writeNativeLibrary(
      code,
      options.target,
      kind,
      name: name,
      installName: installName,
      namesFunctions: options.namesFunctions,
    ),
    header: api.header,
    backend: .of(problem),
    fallback: problem,
  );
  Future<bool> needsRuntime(SourceProgram source) async {
    api = libraryInterface(source, options.target);
    final plan = _plan(source, options);
    try {
      object = await plan.library(api.entries, contract: ssaContract);
      return false;
    } on SsaRefusal catch (refusal) {
      problem = _refused(
        refusal,
        path,
        'library',
        strict: onlySsa || ssaContract != null,
      );
      return true;
    }
  }

  final program = await loadProgram(path, sdk: sdk, needsRuntime: needsRuntime);
  if (object case final code?) return write(code);
  final module = translateExports(
    program,
    api.entries,
    target: options.target,
    checksAssertions: options.checksAssertions,
  );
  return Future.microtask(() async => write(await _emit(module, options)));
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
