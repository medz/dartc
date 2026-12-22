import 'dart:io' show File;
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart' show LibraryKind, Target;
import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_assets/dartc_assets.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_macos/dartc_macos.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:dartc_object/macho_archive.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart' as x64;

import 'search_path.dart';

Fragment emitNativeFunction(
  Target target,
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
  bool hostLinked = false,
  bool frameRoots = false,
}) => switch (target.architecture) {
  .x64 => x64.compileFunction(
    function,
    symbol,
    symbolOf,
    isolated: isolated,
    frameRoots: frameRoots,
  ),
  .arm64 => compileFunction(
    function,
    symbol,
    symbolOf,
    isolated: isolated,
    frameRoots: frameRoots,
    lse: target.kernel == .darwin,
    // Only dartc's Mach-O layout starts the heap state on a page. A host
    // linker places it anywhere, so each access names its low bits.
    pageStarts: target.kernel == .darwin && !hostLinked
        ? const {heapState}
        : const {},
  ),
};

ElfMachine? elfMachineFor(Target target) =>
    switch ((target.kernel, target.architecture)) {
      (.darwin, _) => null,
      (.linux, .arm64) => .arm64,
      (.linux, .x64) => .x64,
    };

Uint8List mutexFor(Target target) => switch (elfMachineFor(target)) {
  final machine? => linuxMutex(machine),
  null => macosMutex(),
};

Uint8List recursiveMutexFor(Target target) => switch (elfMachineFor(target)) {
  final machine? => linuxRecursiveMutex(machine),
  null => macosRecursiveMutex(),
};

Fragment? linuxLeafFor(Target target, String name, String label) =>
    linuxLeaf(elfMachineFor(target)!, name, label);

Fragment? transferFor(Target target) => switch (elfMachineFor(target)) {
  final machine? => linuxByteTransfer(machine, 'linux.move'),
  null => null,
};

Map<String, int> transferStorage(Iterable<Relocation> code) =>
    linuxStorage(code);

/// A linked command can be streamed to a file or read as a single buffer.
final class CommandImage._(final ByteImage _file) {
  Stream<Uint8List> get stream => _file.stream;
  Uint8List get bytes => _file.bytes;
}

/// Links the executable for [target] from the program's native object.
///
/// [assets] names the libraries that the program opens. On macOS the
/// executable refuses to start if dyld would load others in their place.
CommandImage linkNativeExecutable(
  NativeObject code,
  Target target, {
  required String entry,
  required String identifier,
  required bool namesFunctions,
  AssetDemands? assets,
}) {
  if (target.kernel == .darwin) {
    final libraries = assets?.bundledFor(target.label) ?? const {};
    if (libraries.isNotEmpty) {
      code = _withSearchCheck(code, target, entry, libraries);
      entry = searchPathEntry;
    }
  }
  return ._(switch (elfMachineFor(target)) {
    final machine? => linkLinuxCommand(
      code,
      machine,
      main: entry,
      namesFunctions: namesFunctions,
    ),
    null => linkMacho(
      code,
      entry: entry,
      identifier: identifier,
      namesFunctions: namesFunctions,
    ),
  });
}

/// Every backend opens the libraries itself, so the check belongs to the
/// entry that their executables share.
NativeObject _withSearchCheck(
  NativeObject code,
  Target target,
  String entry,
  Map<String, String> libraries,
) {
  final (:functions, :constants) = guardSearchPath(libraries);
  return code.including(
    [
      for (final f in functions)
        emitNativeFunction(
          target,
          f,
          searchPathSymbol(f.declaration),
          (id) => id == guardedEntry ? entry : searchPathSymbol(id),
        ),
    ],
    imports: searchPathImports,
    constants: constants,
  );
}

/// Relocatable objects keep references for the host linker. A shared
/// library resolves them here, using the same layout as an executable.
/// All three library formats include the local arithmetic definitions
/// requested by call relocations as in [linkNativeExecutable].
Uint8List writeNativeLibrary(
  NativeObject code,
  Target target,
  LibraryKind kind, {
  required String name,
  required bool namesFunctions,
  String? installName,
}) {
  final file = Uri.file(name).pathSegments.last;
  final machine = elfMachineFor(target);
  if (kind == .shared) {
    return machine == null
        ? linkMachoLibrary(
            code,
            name: installName ?? File(name).absolute.path,
            identifier: file,
            namesFunctions: namesFunctions,
          )
        : linkElfLibrary(
            code,
            machine,
            name: file,
            namesFunctions: namesFunctions,
          );
  }
  final object = machine == null
      ? writeMachoObject(code)
      : writeElfObject(code, machine);
  if (kind == .object) return object;
  return machine == null
      ? writeArchive(object, '$file.o', code.exports.keys)
      : writeElfArchive(object, '$file.o', code.exports.keys);
}
