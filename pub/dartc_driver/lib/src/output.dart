import 'dart:io' show File;
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart' show LibraryKind, Target;
import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_assets/dartc_assets.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart' show RegisterFile, usesProducts;
import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_macos/dartc_macos.dart';
import 'package:dartc_object/coff.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:dartc_object/macho_archive.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:dartc_runtime/search_path.dart';
import 'package:dartc_windows/dartc_windows.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart' as x64;

/// The code of [function] for programs. Where products are faster on some
/// processors only, it has two bodies, between which each call chooses.
List<Fragment> emitProgramFunction(
  Target target,
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
  bool hostLinked = false,
  bool frameRoots = false,
}) {
  Fragment body(String symbol, {bool fused = false}) => emitNativeFunction(
    target,
    function,
    symbol,
    symbolOf,
    isolated: isolated,
    hostLinked: hostLinked,
    frameRoots: frameRoots,
    fused: fused,
  );
  if (target.architecture != .x64 || !usesProducts(function)) {
    return [body(symbol)];
  }
  final fused = '$symbol.fused', separate = '$symbol.separate';
  return [
    x64.chooseProducts(symbol, fused: fused, separate: separate),
    body(fused, fused: true),
    body(separate),
  ];
}

Fragment emitNativeFunction(
  Target target,
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
  bool hostLinked = false,
  bool frameRoots = false,
  bool fused = false,
}) => switch (target.architecture) {
  .x64 => x64.compileFunction(
    function,
    symbol,
    symbolOf,
    isolated: isolated,
    frameRoots: frameRoots,
    fused: fused,
    abi: x64AbiOf(target),
  ),
  .arm64 => compileFunction(
    function,
    symbol,
    symbolOf,
    isolated: isolated,
    frameRoots: frameRoots,
    lse: hasLse(target),
    isWindows: target.kernel == .windows,
    // Only dartc's Mach-O layout starts the heap state on a page. A host
    // linker places it anywhere, so each access names its low bits.
    pageStarts: target.kernel == .darwin && !hostLinked
        ? const {heapState}
        : const {},
  ),
};

Host hostOf(Target target) => switch (target.kernel) {
  .darwin => .darwin,
  .linux => .linux,
  .windows => .windows,
};

x64.X64Abi x64AbiOf(Target target) =>
    target.kernel == .windows ? .windows : .systemV;

/// Whether every processor that runs [target] has the atomic instructions of
/// ARMv8.1.
bool hasLse(Target target) => target.kernel == .darwin;

CoffMachine _coffMachineFor(Target target) => switch (target.architecture) {
  .arm64 => .arm64,
  .x64 => .x64,
};

RegisterFile registersFor(Target target) => switch (target.architecture) {
  .arm64 => ordinaryRegisters,
  .x64 => x64AbiOf(target).registers,
};

ElfMachine? elfMachineFor(Target target) =>
    switch ((target.kernel, target.architecture)) {
      (.darwin || .windows, _) => null,
      (.linux, .arm64) => .arm64,
      (.linux, .x64) => .x64,
    };

MachoMachine _machoMachineFor(Target target) => switch (target.architecture) {
  .arm64 => .arm64,
  .x64 => .x64,
};

MachoPlatform _platformOf(Target target) => switch (target.system) {
  .macos => .macos,
  .ios => .ios,
  .iosSimulator => .iosSimulator,
  .linux || .android || .windows => throw ArgumentError.value(target),
};

/// The unit of protection of writable data in an image for macOS.
int dataPageBytes(Target target) => _machoMachineFor(target).pageBytes;

/// Orders the functions of a library, which a host linker places.
void packFunctions(Target target, List<Fragment> functions) =>
    switch ((target.kernel, target.architecture)) {
      (_, .x64) => packX64Functions(functions),
      (.linux, .arm64) => packArm64Functions(functions),
      (.darwin || .windows, .arm64) => null,
    };

Uint8List mutexFor(Target target) => switch (elfMachineFor(target)) {
  final machine? => linuxMutex(machine),
  null => macosMutex(),
};

Uint8List recursiveMutexFor(Target target) => switch (elfMachineFor(target)) {
  final machine? => linuxRecursiveMutex(machine),
  null => macosRecursiveMutex(),
};

/// The code of the service [name], if no function in LIR is it.
Fragment? serviceLeafFor(Target target, String name, String label) =>
    switch (elfMachineFor(target)) {
      final machine? => linuxLeaf(machine, name, label),
      null => null,
    };

/// The function of the Linux kernel that reads clocks.
String clockNameFor(Target target) => linuxClockName(elfMachineFor(target)!);

Fragment? transferFor(Target target) => switch (elfMachineFor(target)) {
  final machine? => linuxByteTransfer(machine, 'linux.move'),
  null => null,
};

Map<String, int> transferStorage(Iterable<Relocation> code) =>
    linuxStorage(code);

/// The files with what a program loads while it runs, by name, and a list of
/// them in JSON: which of them each feature needs, their sizes and digests, and
/// what the program tells its own by.
final class ProgramModules(
  final Map<String, Uint8List> files,
  final String manifest,
);

int moduleSignatureBytes(Target target, int length, String name) =>
    codeSignatureSize(length, name, _machoMachineFor(target));

/// Signs a module whose first [codeBytes] are code.
Uint8List signModule(
  Target target,
  ByteImage module,
  String name,
  int codeBytes,
) => signCode(
  module,
  _machoMachineFor(target),
  identifier: name,
  textBytes: codeBytes,
);

/// A linked command can be streamed to a file or read as a single buffer. A
/// split one has [modules].
final class CommandImage._(
  final ByteImage _file,
  final ProgramModules? modules,
) {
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
  bool hasThreadWord = false,
  AssetDemands? assets,
  ProgramModules Function(NativeObject, List<LinkedOverlay>)? modules,
}) {
  ProgramModules? files;
  final output = modules == null
      ? null
      : (NativeObject image, List<LinkedOverlay> overlays) {
          files = modules(image, overlays);
        };
  if (target.kernel == .darwin) {
    final libraries = assets?.bundledFor(target.label) ?? const {};
    if (libraries.isNotEmpty) {
      code = _withSearchCheck(code, target, entry, libraries);
      entry = searchPathEntry;
    }
  }
  final image = switch (target.kernel) {
    .linux => linkLinuxCommand(
      code,
      elfMachineFor(target)!,
      main: entry,
      namesFunctions: namesFunctions,
      threadBytes: hasThreadWord ? 8 : 0,
      overlays: output,
    ),
    .darwin => linkMacho(
      code,
      _machoMachineFor(target),
      entry: entry,
      identifier: identifier,
      namesFunctions: namesFunctions,
      overlays: output,
    ),
    .windows => linkPe(
      code,
      _coffMachineFor(target),
      entry: entry,
      namesFunctions: namesFunctions,
      overlays: output,
    ),
  };
  return ._(image, files);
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
  // The x64 name without a suffix has 32-bit inode numbers.
  final status = target.architecture == .x64 ? r'stat$INODE64' : 'stat';
  String symbol(Declaration id) => switch (id) {
    guardedEntry => entry,
    fileStatus => status,
    _ => searchPathSymbol(id),
  };
  return code.including(
    [
      for (final f in functions)
        emitNativeFunction(target, f, symbol(f.declaration), symbol),
    ],
    imports: searchPathImports.map(symbol),
    constants: constants,
  );
}

/// Relocatable objects keep references for the host linker. A shared
/// library resolves them here, using the same layout as an executable.
/// All of them include the local arithmetic definitions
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
  final names = code.exports.keys;
  switch (target.kernel) {
    case .darwin:
      final machine = _machoMachineFor(target);
      if (kind == .shared) {
        return linkMachoLibrary(
          code,
          machine,
          name: installName ?? File(name).absolute.path,
          identifier: file,
          namesFunctions: namesFunctions,
        );
      }
      final object = writeMachoObject(code, machine, _platformOf(target));
      return kind == .object ? object : writeArchive(object, '$file.o', names);
    case .linux:
      final machine = elfMachineFor(target)!;
      if (kind == .shared) {
        return linkElfLibrary(
          code,
          machine,
          target.system == .android ? .bionic : .glibc,
          name: file,
          namesFunctions: namesFunctions,
        );
      }
      final object = writeElfObject(code, machine);
      return kind == .object
          ? object
          : writeElfArchive(object, '$file.o', names);
    case .windows:
      final machine = _coffMachineFor(target);
      if (kind == .shared) {
        return linkPeLibrary(
          code,
          machine,
          name: file,
          namesFunctions: namesFunctions,
        );
      }
      final object = writeCoffObject(code, machine);
      return kind == .object
          ? object
          : writeCoffArchive(object, '$file.obj', names);
  }
}

/// What linkers need to bind a program to the library called [name], if that is
/// shared and they do not read it itself.
Uint8List? writeLinkedNames(
  NativeObject code,
  Target target,
  LibraryKind kind,
  String name,
) => kind == .shared && target.kernel == .windows
    ? writeImportLibrary(
        _coffMachineFor(target),
        Uri.file(name).pathSegments.last,
        code.exports.keys,
      )
    : null;
