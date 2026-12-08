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
    show MixedBindings, ObjectPlan, SsaObjectContract, declarationOf;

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
  final program = await loadProgram(path, sdk: sdk);
  final plan = options.experimentalSsa && target == .macosArm64
      ? _plan(program, executable: true)
      : null;
  final simplifies = options.optimizations.contains(Optimization.simplifyMir);
  final command = await plan?.command(
    identifier: Uri.file(path).pathSegments.last,
    namesFunctions: options.namesFunctions,
    simplifies: simplifies,
    workers: options.workers,
  );
  if (command != null) return command;
  final module = translateProgram(
    program,
    target: target,
    checksAssertions: options.checksAssertions,
    leaves: plan?.symbols ?? const {},
    bindingSymbol: plan?.bindingSymbol,
  );
  final bindings = plan == null ? null : MixedBindings(plan);
  var code = _emit(module, options, entry: entrySymbol, bindings: bindings);
  if (plan != null) {
    final compilation = await plan.compile(
      roots: plan.referencedBy(code.externals),
      includeExports: false,
      mixed: bindings,
      simplifies: simplifies,
      workers: options.workers,
    );
    code = code.including(compilation.fragments, const {}, executable: true);
  }
  return linkProgram(code, path, options);
}

ObjectPlan _plan(SourceProgram program, {bool executable = false}) =>
    ObjectPlan(
      [
        for (final library in program.libraries)
          if (!library.element.isInSdk)
            for (final unit in library.units) unit.ast,
      ],
      entry: executable ? program.main.element.entryPoint : null,
      refuseInitializer: (init, message) => throw CompileFailure([
        SourceProblem(init.path, init.line, init.column, message),
      ]),
      sdkUnits: (e) => program.sdk
          .where((l) => l.element.uri == e.uri)
          .expand((l) => l.units.map((u) => u.ast)),
    );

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
      options.target == .macosArm64 &&
      (kind == .object || kind == .static)) {
    return _ssaObject(
      program,
      options,
      ssaContract,
      archive: kind == .static ? Uri.file(name).pathSegments.last : null,
    );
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
  SsaObjectContract? contract, {
  String? archive,
}) async {
  final api = libraryInterface(program, options.target);
  final plan = _plan(program);
  final simplifies = options.optimizations.contains(Optimization.simplifyMir);
  final remaining = api.entries
      .where((e) => !plan.exports.containsKey(declarationOf(e.element)))
      .toList();
  ({Uint8List bytes, String header}) result(Uint8List object) => (
    header: api.header,
    bytes: archive == null
        ? object
        : writeArchive(object, '$archive.o', api.entries.map((e) => e.name)),
  );
  if (remaining.isEmpty) {
    final compilation = await plan.compile(
      simplifies: simplifies,
      workers: options.workers,
      onBatch: contract?.onBatch,
    );
    contract?.checkBodies(plan, compilation.fragments);
    return result(plan.writeObject(compilation));
  }
  contract?.beforeLegacyCode();
  final module = translateExports(
    program,
    remaining,
    target: options.target,
    checksAssertions: options.checksAssertions,
    leaves: plan.symbols,
    bindingSymbol: plan.bindingSymbol,
  );
  final bindings = MixedBindings(plan, includesExports: true);
  final code = _emit(module, options, bindings: bindings);
  final compilation = await plan.compile(
    roots: plan.referencedBy(code.externals),
    mixed: bindings,
    simplifies: simplifies,
    workers: options.workers,
    onBatch: contract?.onBatch,
  );
  final fragments = compilation.fragments;
  contract?.checkBodies(plan, fragments);
  final entries = plan.mixedEntries(
    runsEvents: module.eventLoop != null,
    rootIsolate: code.objects.containsKey('.isolate') ? '.isolate' : null,
  );
  return result(
    writeMachoObject(
      code.including([...fragments, ...entries.wrappers], entries.names),
    ),
  );
}

EmittedCode _emit(
  HirModule module,
  CompileOptions options, {
  String? entry,
  MixedBindings? bindings,
}) {
  final optimizesLowering = options.optimizations.contains(
    Optimization.foldLir,
  );
  return emitCode(
    lowerProgram(
      optimizeProgram(module, enabled: options.optimizations),
      system: options.target.system,
      bindings: bindings,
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
