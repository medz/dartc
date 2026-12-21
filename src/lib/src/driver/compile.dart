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
        CommandImage,
        DartLibrary,
        DartLinkage,
        EmitDart,
        linkNativeExecutable,
        writeNativeLibrary,
        ObjectPlan,
        SsaCodeContract,
        SsaRefusal,
        EmitCommand,
        AssetDemands,
        SsaObjectContract;

export 'package:dartc_driver/dartc_driver.dart'
    show
        AssetDemands,
        AssetFailure,
        CodeSupply,
        SsaVerificationError,
        parseAssets,
        runBuildHooks;

enum Backend() {
  ssa,
  mixed,
  legacy,
}

typedef SsaExecutableContract = SsaCodeContract;

/// How many of an executable's functions `pub/` built, of all of them.
typedef Ownership = ({int pub, int all});

final class ExecutableBuild(
  final CommandImage image, {
  int? linked,
  final SourceProblem? fallback,
}) {
  final Backend backend = _backend(linked);
  final Ownership functions = (
    pub: linked ?? image.functions,
    all: image.functions,
  );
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
  ObjectPlan? plan;
  EmitCommand? emit;
  SourceProblem? problem;

  Future<bool> needsRuntime(SourceProgram source) async {
    sources?.addAll(source.libraries.expand((l) => l.units.map((u) => u.path)));
    plan = _plan(source, options, executable: true, verifiesSsa: verifiesSsa);
    try {
      emit = await plan!.command(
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
        strict: onlySsa || contract?.allowsLegacy == false,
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
  final translated = await _translate(
    plan!,
    contract,
    problem,
    ([linked]) => translateProgram(
      program!,
      target: options.target,
      checksAssertions: options.checksAssertions,
      linked: linked,
      assets: assets,
    ),
  );
  program = null;
  plan = null;
  return Future.microtask(
    () => _link(translated, options, identifier, contract, assets),
  );
}

Backend _backend(int? linked) => switch (linked) {
  null => .ssa,
  0 => .legacy,
  _ => .mixed,
};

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

/// Mixed translation, or the existing compiler alone when `pub/` cannot link.
Future<(HirModule, EmitDart?, SourceProblem?)> _translate(
  ObjectPlan plan,
  SsaCodeContract? contract,
  SourceProblem? problem,
  HirModule Function([DartLibrary?]) translate,
) async {
  try {
    final linked = await plan.open();
    return (translate(linked), linked.emit, problem);
  } on CompileFailure catch (failure) {
    if (!_canFallBack(failure, contract)) rethrow;
    return (translate(), null, failure.problems.first);
  }
}

SourceProblem _problem(SsaRefusal refusal, String path) => SourceProblem(
  refusal.position?.path ?? path,
  refusal.position?.line ?? 1,
  refusal.position?.column ?? 1,
  'Not supported yet: ${refusal.reason}.',
);

Future<ExecutableBuild> _link(
  (HirModule, EmitDart?, SourceProblem?) translated,
  CompileOptions options,
  String identifier,
  SsaExecutableContract? contract,
  AssetDemands? assets,
) async {
  final (object: code, :entry, :owned) = await _emit(
    translated.$1,
    options,
    compiler: translated.$2,
    contract: contract,
    entry: entrySymbol,
  );
  final image = linkNativeExecutable(
    code,
    options.target,
    entry: entry!,
    identifier: identifier,
    namesFunctions: options.namesFunctions,
    assets: assets,
  );
  return ExecutableBuild(image, linked: owned, fallback: translated.$3);
}

bool _canFallBack(CompileFailure failure, SsaCodeContract? contract) =>
    contract == null &&
    failure.problems.every((p) => p.message.startsWith('Not supported yet: '));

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
  ObjectPlan? plan;
  SourceProblem? problem;
  late final LibraryInterface api;
  LibraryBuild write(NativeObject code, int? linked, SourceProblem? fallback) =>
      (
        bytes: writeNativeLibrary(
          code,
          options.target,
          kind,
          name: name,
          installName: installName,
          namesFunctions: options.namesFunctions,
        ),
        header: api.header,
        backend: _backend(linked),
        fallback: fallback,
      );
  Future<bool> needsRuntime(SourceProgram source) async {
    api = libraryInterface(source, options.target);
    plan = _plan(source, options);
    try {
      object = await plan!.library(api.entries, contract: ssaContract);
      return false;
    } on SsaRefusal catch (refusal) {
      problem = _refused(
        refusal,
        path,
        'library',
        strict: onlySsa || ssaContract?.allowsLegacy == false,
      );
      return true;
    }
  }

  final program = await loadProgram(path, sdk: sdk, needsRuntime: needsRuntime);
  if (object case final code?) return write(code, null, null);
  final (module, compiler, fallback) = await _translate(
    plan!,
    ssaContract,
    problem,
    ([linked]) => translateExports(
      program,
      api.entries,
      target: options.target,
      checksAssertions: options.checksAssertions,
      linked: linked,
    ),
  );
  plan = null;
  return Future.microtask(() async {
    final (object: code, :owned, entry: _) = await _emit(
      module,
      options,
      compiler: compiler,
      contract: ssaContract,
    );
    return write(code, owned, fallback);
  });
}

Future<EmittedCode> _emit(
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
