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
  final CommandImage image, {
  int? linked,
  final SourceProblem? fallback,
}) {
  final ExecutableBackend backend = switch (linked) {
    null => .ssa,
    0 => .legacy,
    _ => .mixed,
  };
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
        collectsAlways: options.collectsAlways,
        contract: contract,
      );
      return false;
    } on SsaRefusal catch (refusal) {
      final reason = _problem(refusal, source.main.units.first.path);
      if (onlySsa || (contract != null && !contract.allowsLegacy)) {
        throw CompileFailure([reason.because('this executable requires SSA')]);
      }
      problem = reason;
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
  HirModule translate([DartLibrary? linked]) => translateProgram(
    program!,
    target: options.target,
    checksAssertions: options.checksAssertions,
    linked: linked,
    assets: assets,
  );
  HirModule module;
  EmitDart? compiler;
  try {
    final linked = await plan!.open();
    module = translate(linked);
    compiler = linked.emit;
  } on CompileFailure catch (failure) {
    if (!_canFallBack(failure, contract)) rethrow;
    problem = failure.problems.first;
    module = translate();
  }
  program = null;
  plan = null;
  return Future.microtask(
    () => _link(module, options, identifier, compiler, contract, problem),
  );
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
  EmitDart? compiler,
  SsaExecutableContract? contract,
  SourceProblem? problem,
) async {
  final (object: code, :entry, :owned) = await _emit(
    module,
    options,
    compiler: compiler,
    contract: contract,
    entry: entrySymbol,
  );
  final image = linkNativeExecutable(
    code,
    options.target,
    entry: entry!,
    identifier: identifier,
    namesFunctions: options.namesFunctions,
  );
  return ExecutableBuild(image, linked: owned, fallback: problem);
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
  Uint8List write(NativeObject object) => writeNativeLibrary(
    object,
    options.target,
    kind,
    name: name,
    installName: installName,
    namesFunctions: options.namesFunctions,
  );
  NativeObject? object;
  DartLibrary? linked;
  late final LibraryInterface api;
  Future<bool> needsRuntime(SourceProgram source) async {
    if (kind == .shared && ssaContract != null) {
      throw CompileFailure([
        source.main.units.first.problemAt(
          0,
          'Not supported yet: SSA builds objects and static libraries.',
        ),
      ]);
    }
    api = libraryInterface(source, options.target);
    if (kind == .shared) return true;
    final plan = _plan(source, options);
    try {
      object = await plan.library(api.entries, contract: ssaContract);
      if (object != null) return false;
      ssaContract?.beforeLegacyCode();
      linked = await plan.open();
    } on SsaRefusal catch (refusal) {
      if (ssaContract != null) throw CompileFailure([_problem(refusal, path)]);
    } on CompileFailure catch (failure) {
      if (!_canFallBack(failure, ssaContract)) rethrow;
    }
    return true;
  }

  final program = await loadProgram(path, sdk: sdk, needsRuntime: needsRuntime);
  final header = api.header;
  if (object case final code?) return (header: header, bytes: write(code));
  HirModule module;
  EmitDart? compiler;
  HirModule translate(DartLibrary? library) => translateExports(
    program,
    api.entries,
    target: options.target,
    checksAssertions: options.checksAssertions,
    linked: library,
  );
  try {
    module = translate(linked);
    compiler = linked?.emit;
  } on CompileFailure catch (failure) {
    if (linked == null || !_canFallBack(failure, ssaContract)) rethrow;
    module = translate(null);
  }
  return Future.microtask(() async {
    final code = await _emit(
      module,
      options,
      compiler: compiler,
      contract: ssaContract,
    );
    return (bytes: write(code.object), header: header);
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
