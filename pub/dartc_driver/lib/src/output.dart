import 'dart:io' show File;
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart' show LibraryKind, Target;
import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_assets/dartc_assets.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/verify.dart' show verifyLir;
import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_macos/dartc_macos.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:dartc_object/macho_archive.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart' as x64;

import 'search_path.dart';

final numericArities = {
  for (final e in numericServices.entries) e.key: e.value.arity,
};

String _numericSymbol(Declaration id) => '${id.library}.${id.name}';

final _math = {for (final id in numericServices.keys) _numericSymbol(id): id};

/// Both native entry paths use the same private arithmetic symbols. Follow
/// their ordinary relocations before choosing a final file format, so an
/// object or archive is as self-contained as a command or a shared library.
NativeObject _withNumbers(NativeObject code, Target target) {
  final needed = <Declaration>{};
  final queue = <Declaration>[];
  final constants = <String, Uint8List>{};
  void visit(String symbol) {
    final id = _math[symbol];
    if (id != null && needed.add(id)) queue.add(id);
  }

  for (final r in code.text.relocations) {
    visit(r.symbol);
  }
  final functions = <Fragment>[];
  while (queue.isNotEmpty) {
    final id = queue.removeLast();
    final body = numericServices[id]!.build();
    verifyLir(body, numericArities);
    final f = emitNativeFunction(
      target,
      body,
      _numericSymbol(id),
      _numericSymbol,
    );
    functions.add(f);
    for (final r in f.relocations) {
      visit(r.symbol);
      if (numericTables[r.symbol] case final table?) {
        constants.putIfAbsent(r.symbol, table);
      }
    }
  }
  // A load of two doubles must not cross a page, which costs tens of cycles.
  return code.including(functions, constants: constants, constantAlignment: 16);
}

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
    lse: target == .macosArm64,
    // Only dartc's Mach-O layout starts the heap state on a page. A host
    // linker places it anywhere, so each access names its low bits.
    pageStarts: target == .macosArm64 && !hostLinked
        ? const {heapState}
        : const {},
  ),
};

ElfMachine? elfMachineFor(Target target) => switch (target) {
  .macosArm64 => null,
  .linuxArm64 => .arm64,
  .linuxX64 => .x64,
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
final class CommandImage._(final ByteImage _file, final int functions) {
  Stream<Uint8List> get stream => _file.stream;
  Uint8List get bytes => _file.bytes;
}

/// Links the executable for [target] from the program's native object.
///
/// A call relocation to `dartc:math.<name>` requests a local definition
/// from [NumericFunction]. The caller uses the target ABI for that
/// function's arguments and result. The driver includes its transitive
/// callees and tables. An ordinary external name such as `sin` remains
/// a separate symbol.
///
/// [assets] names the libraries that the program opens. On macOS the
/// executable refuses to start if dyld would load others in their place.
CommandImage linkNativeExecutable(
  NativeObject code,
  Target target, {
  required String entry,
  String? capabilities,
  required String identifier,
  required bool namesFunctions,
  AssetDemands? assets,
}) {
  code = _withNumbers(code, target);
  if (target.system == .macos) {
    final libraries = assets?.bundledFor(target.label) ?? const {};
    if (libraries.isNotEmpty) {
      code = _withSearchCheck(code, target, entry, libraries);
      entry = searchPathEntry;
    }
  }
  final file = switch (elfMachineFor(target)) {
    final machine? => linkLinuxCommand(
      code,
      machine,
      main: entry,
      capabilities: capabilities,
      namesFunctions: namesFunctions,
    ),
    null => linkMacho(
      code,
      entry: entry,
      identifier: identifier,
      namesFunctions: namesFunctions,
    ),
  };
  return CommandImage._(
    file,
    code.functionNames.length + code.text.inlineOnly.length,
  );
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
  code = _withNumbers(code, target);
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
