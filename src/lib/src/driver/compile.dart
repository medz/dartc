import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart'
    show CompileOptions, LibraryKind, Optimization;
import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/image.dart';
import 'package:dartc_compiler/lower.dart';
import 'package:dartc_compiler/optimize.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_compiler/translate.dart';
import 'package:dartc_driver/dartc_driver.dart'
    show Declaration, Fragment, ObjectPlan;

/// Compiles the program at [path], which uses [sdk], to an executable.
///
/// Throws [CompileFailure] if the program has an error or is not supported
/// yet.
Future<Uint8List> buildProgram(
  String path,
  SdkSources sdk,
  CompileOptions options,
) async {
  final target = options.target;
  final module = translateProgram(
    await loadProgram(path, sdk: sdk),
    target: target,
    checksAssertions: options.checksAssertions,
  );
  return linkProgram(_emit(module, options, entry: entrySymbol), path, options);
}

/// The executable of the program at [path], whose code is [code].
Uint8List linkProgram(EmittedCode code, String path, CompileOptions options) =>
    switch (options.target.system) {
      .macos => linkMacho(
        code,
        entry: entrySymbol,
        identifier: Uri.file(path).pathSegments.last,
        namesFunctions: options.namesFunctions,
      ),
      .linux => linkElf(
        code,
        entry: linuxEntrySymbol,
        namesFunctions: options.namesFunctions,
      ),
    };

/// What a native object fixture requires the new backend to produce.
final class SsaObjectContract({
  required final Set<Declaration> requiredBodies,
  final bool allowsLegacy = false,
}) {
  void beforeLegacyCode() {
    if (!allowsLegacy) {
      throw StateError('This object must not generate legacy machine code.');
    }
  }

  void checkBodies(ObjectPlan plan, Iterable<Fragment> fragments) {
    final emitted = {for (final fragment in fragments) fragment.symbol};
    for (final body in requiredBodies) {
      if (emitted.contains(plan.symbols[body])) continue;
      throw StateError(
        'The new backend did not emit ${body.name} in ${body.library}.',
      );
    }
  }
}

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
  if (options.experimentalSsa &&
      kind == .object &&
      options.target == .macosArm64) {
    return _ssaObject(program, options, ssaContract);
  }
  if (ssaContract != null) {
    throw StateError('This object must enter the new backend.');
  }
  final (:module, :header) = translateLibrary(
    program,
    target: options.target,
    checksAssertions: options.checksAssertions,
  );
  final code = _emit(module!, options);
  final bytes = switch (options.target.system) {
    .macos => _macosLibrary(
      code,
      kind,
      name,
      options.namesFunctions,
      installName,
    ),
    .linux => _linuxLibrary(
      code,
      kind,
      Uri.file(name).pathSegments.last,
      options.namesFunctions,
    ),
  };
  return (bytes: bytes, header: header);
}

/// A macOS ARM64 object of [program], in which the SSA compiler builds the
/// functions it supports and this compiler the rest, which may call them.
Future<({Uint8List bytes, String header})> _ssaObject(
  SourceProgram program,
  CompileOptions options,
  SsaObjectContract? contract,
) async {
  final plan = ObjectPlan([
    for (final library in program.libraries)
      if (!library.element.isInSdk)
        for (final unit in library.units) unit.ast,
  ]);
  final simplifies = options.optimizations.contains(Optimization.simplifyMir);
  final (:module, :header) = translateLibrary(
    program,
    target: options.target,
    checksAssertions: options.checksAssertions,
    leaves: plan.symbols,
    leafExports: plan.exports.keys.toSet(),
  );
  if (module == null) {
    final fragments = await plan.compile(simplifies: simplifies);
    contract?.checkBodies(plan, fragments);
    return (bytes: plan.writeObject(fragments), header: header);
  }
  final code = _emit(module, options, ssaContract: contract);
  final declarations = {
    for (final MapEntry(:key, :value) in plan.symbols.entries) value: key,
  };
  final fragments = await plan.compile(
    roots: [for (final name in code.externals) ?declarations[name]],
    simplifies: simplifies,
  );
  contract?.checkBodies(plan, fragments);
  final exported = {
    for (final MapEntry(:key, :value) in plan.exports.entries)
      value: plan.symbols[key]!,
  };
  return (
    bytes: writeMachoObject(code.including(fragments, exported)),
    header: header,
  );
}

EmittedCode _emit(
  HirModule module,
  CompileOptions options, {
  String? entry,
  SsaObjectContract? ssaContract,
}) {
  ssaContract?.beforeLegacyCode();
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

Uint8List _macosLibrary(
  EmittedCode code,
  LibraryKind kind,
  String name,
  bool namesFunctions,
  String? installName,
) {
  final file = Uri.file(name).pathSegments.last;
  return switch (kind) {
    .object => writeMachoObject(code),
    .static => writeArchive(
      writeMachoObject(code),
      '$file.o',
      code.exports.keys,
    ),
    .shared => linkMachoLibrary(
      code,
      name: installName ?? File(name).absolute.path,
      identifier: file,
      namesFunctions: namesFunctions,
    ),
  };
}

Uint8List _linuxLibrary(
  EmittedCode code,
  LibraryKind kind,
  String name,
  bool namesFunctions,
) => switch (kind) {
  .object => writeElfObject(code),
  .static => writeElfArchive(
    writeElfObject(code),
    '$name.o',
    code.exports.keys,
  ),
  .shared => linkElfLibrary(code, name: name, namesFunctions: namesFunctions),
};
